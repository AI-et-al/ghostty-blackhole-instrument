import AppKit
import CoreVideo
import OpenGL.GL3
import QuartzCore

private func E(_ v: Int32) -> GLenum { GLenum(v) }
private let RECT = GLenum(GL_TEXTURE_RECTANGLE)

/// Runs the Ghostty shader, unmodified, over the captured screen. Ghostty's inputs
/// are supplied by a prelude; `texture(iChannel0, uv)` is redirected to the capture.
///
/// The shader's output is opaque: a whole lensed picture. Drawing that over the
/// screen would replace everything with a copy that is a frame or two old, so the
/// last step turns it into premultiplied alpha instead. A pixel is covered only
/// where the lensed colour differs from what is already on screen, which leaves
/// everything the hole is not visibly bending live underneath.
///
/// With one hole that happens in a single pass. With several, each hole has to bend
/// the picture the previous one produced, or their fields would not add up (text
/// near two holes would show twice). So the holes are applied in turn to an
/// offscreen copy, and one last pass compares the result with the capture.
final class HoleLayer: CAOpenGLLayer {
    static let vertexSource = """
    #version 410 core
    void main() { vec2 p = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2); gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0); }
    """
    static let prelude = """
    #version 410 core
    uniform vec3 iResolution; uniform float iTime; uniform float iTimeDelta; uniform int iFrame; uniform vec4 iDate;
    uniform vec4 iCurrentCursor, iPreviousCursor, iCurrentCursorColor, iPreviousCursorColor;
    uniform float iTimeCursorChange; uniform vec3 iPalette[256];
    uniform sampler2DRect ovlScreen;   // the picture to bend: the capture (top row first) or an offscreen copy (bottom row first)
    uniform vec2 ovlScreenSize; uniform float ovlSrcFlip;
    uniform vec4 ovlSurface;           // the rectangle the shader sees as its whole screen: origin and size, display pixels, y down
    uniform vec2 ovlDisplay;           // the display's size in pixels
    uniform vec2 ovlFlip;              // mirrors the hole's home corner; the picture itself is not mirrored
    uniform float ovlFade; uniform vec2 ovlAlpha; uniform float ovlRaw; uniform float ovlDebug;
    uniform float ovlLook[14];         // the disk look, in DiskLook's field order (see prepareShader)
    vec4 ovlAt(vec2 uv) {
        vec2 d = (ovlSurface.xy + uv * ovlSurface.zw) / ovlDisplay;
        return texture(ovlScreen, vec2(d.x, mix(d.y, 1.0 - d.y, ovlSrcFlip)) * ovlScreenSize);
    }
    vec4 ovlSample(vec2 uv) { vec2 q = clamp(uv, 0.0, 1.0); return ovlAt(mix(q, 1.0 - q, ovlFlip)); }
    #define texture(s, uv) ovlSample(uv)
    #line 1

    """
    static let epilogue = """

    #undef texture
    out vec4 ovlOut;
    void main() {
        vec2 uv = (vec2(gl_FragCoord.x, ovlDisplay.y - gl_FragCoord.y) - ovlSurface.xy) / ovlSurface.zw;   // top-down, as in Ghostty
        vec4 c;
        mainImage(c, mix(uv, 1.0 - uv, ovlFlip) * iResolution.xy);
        vec3 base = ovlAt(uv).rgb;
        if (ovlRaw > 0.5) { ovlOut = vec4(mix(base, c.rgb, ovlFade), 1.0); return; }
        vec3 d = abs(c.rgb - base);
        float a = smoothstep(ovlAlpha.x, ovlAlpha.y, max(d.r, max(d.g, d.b))) * ovlFade;
        ovlOut = vec4(c.rgb * a, a);
        if (ovlDebug > 0.5) ovlOut = ovlOut * 0.7 + vec4(0.3, 0.0, 0.0, 0.3);
    }
    """
    static let compositeSource = """
    #version 410 core
    uniform sampler2DRect ovlFinal; uniform sampler2DRect ovlBase;
    uniform vec2 ovlBaseScale; uniform float ovlHeight; uniform vec2 ovlAlpha; uniform float ovlDebug;
    out vec4 ovlOut;
    void main() {
        vec3 f = texture(ovlFinal, gl_FragCoord.xy).rgb;
        vec3 b = texture(ovlBase, vec2(gl_FragCoord.x, ovlHeight - gl_FragCoord.y) * ovlBaseScale).rgb;
        vec3 d = abs(f - b);
        float a = smoothstep(ovlAlpha.x, ovlAlpha.y, max(d.r, max(d.g, d.b)));
        ovlOut = vec4(f * a, a);
        if (ovlDebug > 0.5) ovlOut = ovlOut * 0.7 + vec4(0.3, 0.0, 0.0, 0.3);
    }
    """

    let scene: Scene
    let capture: ScreenCapture
    var alphaBand: (Float, Float) = (0.012, 0.06)
    var log: (String) -> Void = { _ in }
    /// Tint everything each hole shades, to see where the helper thinks the hole is.
    var debugTint = false
    /// Least time between frames; 0 draws on every display refresh.
    var minInterval = 0.0

    private let lock = NSLock()
    private var pendingSource: String?
    private var program: GLuint = 0, composite: GLuint = 0, vao: GLuint = 0
    private var loc: [String: GLint] = [:], compositeLoc: [String: GLint] = [:]
    private var tex: GLuint = 0, texSerial = -1, texW = 0, texH = 0
    private var held: CVPixelBuffer?
    private var captureFBO: GLuint = 0
    private var passFBO: [GLuint] = [0, 0], passTex: [GLuint] = [0, 0], passW = 0, passH = 0
    private(set) var framesDrawn = 0
    private var seenWidth = 0, seenHeight = 0
    private var lastDrawAt = 0.0
    private var lastLookAt = 0.0
    private var surface = CGRect.zero
    private var look: [GLfloat] = []          // what is on screen now; eases toward the knob's setting

    private struct Placed {
        var hole: HoleState
        var flipX: Bool, flipY: Bool
        var time: Double, changed: Double, fade: Double
        var x: Int, y: Int, w: Int, h: Int          // GL pixels, origin bottom-left
    }

    init(scene: Scene, capture: ScreenCapture) {
        self.scene = scene
        self.capture = capture
        super.init()
        isOpaque = false
        isAsynchronous = true
        colorspace = CGColorSpace(name: CGColorSpace.displayP3)
    }

    override init(layer: Any) {
        let other = layer as! HoleLayer
        scene = other.scene
        capture = other.capture
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Hand over a new shader body; it is compiled on the next frame.
    func setShader(_ body: String) { lock.lock(); pendingSource = body; lock.unlock() }

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        let attrs: [CGLPixelFormatAttribute] = [
            kCGLPFADisplayMask, CGLPixelFormatAttribute(mask),
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_GL4_Core.rawValue),
            kCGLPFAColorSize, CGLPixelFormatAttribute(24),
            kCGLPFAAlphaSize, CGLPixelFormatAttribute(8),
            kCGLPFAAccelerated,
            CGLPixelFormatAttribute(0),
        ]
        var pf: CGLPixelFormatObj?
        var n: GLint = 0
        CGLChoosePixelFormat(attrs, &pf, &n)
        return pf ?? super.copyCGLPixelFormat(forDisplayMask: mask)
    }

    /// Skipping a refresh leaves the last frame up, which is how the frame-rate cap works.
    override func canDraw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj,
                          forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) -> Bool {
        CACurrentMediaTime() - lastDrawAt >= minInterval - 0.004
    }

    override func draw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj,
                       forLayerTime t: CFTimeInterval, displayTime ts: UnsafePointer<CVTimeStamp>?) {
        CGLSetCurrentContext(ctx)
        lastDrawAt = CACurrentMediaTime()
        compileIfNeeded()
        // Core Animation sets the viewport to the layer's real backing size; trust that
        // over our own arithmetic, or the picture is stretched whenever the two differ.
        var vp = [GLint](repeating: 0, count: 4)
        glGetIntegerv(E(GL_VIEWPORT), &vp)
        let w = Int(vp[2]), h = Int(vp[3])
        if w != seenWidth || h != seenHeight { seenWidth = w; seenHeight = h; log("drawing at \(w) x \(h) px") }
        var target: GLint = 0
        glGetIntegerv(E(GL_FRAMEBUFFER_BINDING), &target)

        glDisable(E(GL_SCISSOR_TEST))
        glDisable(E(GL_BLEND))
        glClearColor(0, 0, 0, 0)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT))

        let state = scene.snapshot()
        let now = CACurrentMediaTime()
        surface = state.surface
        // Turning the knob morphs the disk; it never snaps, even when a detent is clicked past.
        let wanted = state.look.map { GLfloat($0) }
        if look.count != wanted.count { look = wanted }
        else {
            let k = GLfloat(1 - exp(-min(now - lastLookAt, 0.1) / 0.12))
            for i in look.indices { look[i] += (wanted[i] - look[i]) * k }
        }
        lastLookAt = now
        let placed = holes(state, now: now, w, h)
        if program != 0, !placed.isEmpty, w > 0, h > 0, bindCapture(ctx) {
            glBindVertexArray(vao)
            if placed.count == 1 {
                drawDirect(placed[0], w, h)
            } else {
                drawChained(placed, w, h, target: GLuint(target))
            }
            glDisable(E(GL_SCISSOR_TEST))
            glDisable(E(GL_BLEND))
            glBindVertexArray(0)
            glUseProgram(0)
            framesDrawn += 1
        }
        super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: t, displayTime: ts)
    }

    // ---------------------------------------------------------------- passes --

    /// One hole: bend the capture and write alpha straight into the layer.
    private func drawDirect(_ p: Placed, _ w: Int, _ h: Int) {
        glUseProgram(program)
        glEnable(E(GL_BLEND))
        glBlendFunc(E(GL_ONE), E(GL_ONE_MINUS_SRC_ALPHA))
        useSource(tex, texW, texH, flipped: false, w, h)
        glUniform1f(u("ovlRaw"), 0)
        shade(p)
    }

    /// Several holes: apply each to the picture the previous one left, offscreen,
    /// then cover the screen only where the end result differs from the capture.
    private func drawChained(_ placed: [Placed], _ w: Int, _ h: Int, target: GLuint) {
        ensurePassTargets(w, h)
        glBindFramebuffer(E(GL_READ_FRAMEBUFFER), captureFBO)
        glFramebufferTexture2D(E(GL_READ_FRAMEBUFFER), E(GL_COLOR_ATTACHMENT0), RECT, tex, 0)
        glBindFramebuffer(E(GL_DRAW_FRAMEBUFFER), passFBO[0])
        glBlitFramebuffer(0, 0, GLint(texW), GLint(texH), 0, GLint(h), GLint(w), 0,      // the capture is top row first
                          GLbitfield(GL_COLOR_BUFFER_BIT), E(GL_LINEAR))
        glUseProgram(program)
        glUniform1f(u("ovlRaw"), 1)
        var cur = 0
        for (i, p) in placed.enumerated() {
            if i == 0 {
                glBindFramebuffer(E(GL_FRAMEBUFFER), passFBO[0])
                useSource(tex, texW, texH, flipped: false, w, h)
            } else {
                let next = 1 - cur
                glDisable(E(GL_SCISSOR_TEST))
                glBindFramebuffer(E(GL_READ_FRAMEBUFFER), passFBO[cur])
                glBindFramebuffer(E(GL_DRAW_FRAMEBUFFER), passFBO[next])
                glBlitFramebuffer(0, 0, GLint(w), GLint(h), 0, 0, GLint(w), GLint(h),
                                  GLbitfield(GL_COLOR_BUFFER_BIT), E(GL_NEAREST))
                glBindFramebuffer(E(GL_FRAMEBUFFER), passFBO[next])
                useSource(passTex[cur], w, h, flipped: true, w, h)
                cur = next
            }
            shade(p)
        }

        glBindFramebuffer(E(GL_FRAMEBUFFER), target)
        glUseProgram(composite)
        glEnable(E(GL_BLEND))
        glBlendFunc(E(GL_ONE), E(GL_ONE_MINUS_SRC_ALPHA))
        glActiveTexture(E(GL_TEXTURE0)); glBindTexture(RECT, passTex[cur])
        glActiveTexture(E(GL_TEXTURE1)); glBindTexture(RECT, tex)
        glActiveTexture(E(GL_TEXTURE0))
        glUniform1i(cu("ovlFinal"), 0)
        glUniform1i(cu("ovlBase"), 1)
        glUniform2f(cu("ovlBaseScale"), GLfloat(texW) / GLfloat(w), GLfloat(texH) / GLfloat(h))
        glUniform1f(cu("ovlHeight"), GLfloat(h))
        glUniform2f(cu("ovlAlpha"), alphaBand.0, alphaBand.1)
        glUniform1f(cu("ovlDebug"), debugTint ? 1 : 0)
        let x0 = placed.map { $0.x }.min()!, y0 = placed.map { $0.y }.min()!
        let x1 = placed.map { $0.x + $0.w }.max()!, y1 = placed.map { $0.y + $0.h }.max()!
        glEnable(E(GL_SCISSOR_TEST))
        glScissor(GLint(x0), GLint(y0), GLsizei(x1 - x0), GLsizei(y1 - y0))
        glDrawArrays(E(GL_TRIANGLES), 0, 3)
    }

    private func useSource(_ texture: GLuint, _ tw: Int, _ th: Int, flipped: Bool, _ w: Int, _ h: Int) {
        glActiveTexture(E(GL_TEXTURE0))
        glBindTexture(RECT, texture)
        glUniform1i(u("ovlScreen"), 0)
        glUniform2f(u("ovlScreenSize"), GLfloat(tw), GLfloat(th))
        glUniform1f(u("ovlSrcFlip"), flipped ? 1 : 0)
        glUniform3f(u("iResolution"), GLfloat(surface.width), GLfloat(surface.height), 1)
        glUniform4f(u("ovlSurface"), GLfloat(surface.minX), GLfloat(surface.minY), GLfloat(surface.width), GLfloat(surface.height))
        glUniform2f(u("ovlDisplay"), GLfloat(w), GLfloat(h))
        if look.count == 14 { glUniform1fv(u("ovlLook"), 14, look) }
        glUniform2f(u("ovlAlpha"), alphaBand.0, alphaBand.1)
        glUniform1f(u("ovlDebug"), debugTint ? 1 : 0)
    }

    private func shade(_ p: Placed) {
        let hole = p.hole
        glEnable(E(GL_SCISSOR_TEST))
        glScissor(GLint(p.x), GLint(p.y), GLsizei(p.w), GLsizei(p.h))
        glUniform1f(u("iTime"), GLfloat(p.time))
        glUniform1f(u("iTimeCursorChange"), GLfloat(p.changed))
        glUniform4f(u("iCurrentCursorColor"), hole.cursor.x, hole.cursor.y, hole.cursor.z, 1)
        glUniform4f(u("iPreviousCursorColor"), hole.prevCursor.x, hole.prevCursor.y, hole.prevCursor.z, 1)
        for (slot, c) in hole.palette { glUniform3f(u("iPalette[\(slot)]"), c.x, c.y, c.z) }
        glUniform2f(u("ovlFlip"), p.flipX ? 1 : 0, p.flipY ? 1 : 0)
        glUniform1f(u("ovlFade"), GLfloat(p.fade))
        glDrawArrays(E(GL_TRIANGLES), 0, 3)
    }

    /// Where the shader will put each hole right now, so only that part of the screen
    /// is shaded, and never anything outside the surface. The lensing window is
    /// exp(-(r / reach rh)^2): past about 2.6 reach the bend is far below a pixel.
    private func holes(_ state: SceneState, now: Double, _ w: Int, _ h: Int) -> [Placed] {
        let s = state.surface
        guard s.width > 1, s.height > 1, w > 0, h > 0 else { return [] }
        let reveal = smoothstep(0, 0.35, now - state.shownAt)
        var out: [Placed] = []
        for hole in state.holes {
            var fade = smoothstep(0, 1.2, now - hole.appearedAt) * reveal
            if let gone = hole.goneAt { fade *= 1 - smoothstep(0, 0.8, now - gone) }
            guard fade > 0, let spot = holeSpot(hole, state, now: now) else { continue }
            let reach = 2.6 * state.lensReach * spot.radiusMax + 24.0
            let left = max(max(0, Double(s.minX)), spot.x - reach), right = min(min(Double(w), Double(s.maxX)), spot.x + reach)
            let top = max(max(0, Double(s.minY)), spot.y - reach), bottom = min(min(Double(h), Double(s.maxY)), spot.y + reach)
            let x0 = Int(floor(left)), x1 = Int(ceil(right)), y0 = h - Int(ceil(bottom)), y1 = h - Int(floor(top))
            guard x1 > x0, y1 > y0 else { continue }
            out.append(Placed(hole: hole, flipX: spot.flipX, flipY: spot.flipY, time: spot.time, changed: spot.changed,
                              fade: fade, x: x0, y: y0, w: x1 - x0, h: y1 - y0))
        }
        return out
    }

    // ------------------------------------------------------------- resources --

    private func u(_ name: String) -> GLint {
        if let l = loc[name] { return l }
        let l = glGetUniformLocation(program, name)
        loc[name] = l
        return l
    }

    private func cu(_ name: String) -> GLint {
        if let l = compositeLoc[name] { return l }
        let l = glGetUniformLocation(composite, name)
        compositeLoc[name] = l
        return l
    }

    private func makeRectTexture() -> GLuint {
        var t: GLuint = 0
        glGenTextures(1, &t)
        glBindTexture(RECT, t)
        glTexParameteri(RECT, E(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
        glTexParameteri(RECT, E(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(RECT, E(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(RECT, E(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)
        return t
    }

    /// Wrap the newest captured frame as a rectangle texture (no copy).
    private func bindCapture(_ ctx: CGLContextObj) -> Bool {
        if tex == 0 { tex = makeRectTexture() }
        glActiveTexture(E(GL_TEXTURE0))
        glBindTexture(RECT, tex)
        guard let (buffer, serial) = capture.take() else { texSerial = -1; held = nil; return false }
        if serial != texSerial {
            guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return false }
            let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
            let err = CGLTexImageIOSurface2D(ctx, RECT, E(GL_RGBA), GLsizei(bw), GLsizei(bh),
                                             E(GL_BGRA), E(GL_UNSIGNED_INT_8_8_8_8_REV), surface, 0)
            guard err == kCGLNoError else { return false }
            held = buffer            // keeps the surface out of the capture pool while we sample it
            texSerial = serial
            texW = bw; texH = bh
        }
        return true
    }

    private func ensurePassTargets(_ w: Int, _ h: Int) {
        if captureFBO == 0 { glGenFramebuffers(1, &captureFBO) }
        guard w != passW || h != passH || passTex[0] == 0 else { return }
        for i in 0..<2 {
            if passTex[i] != 0 { glDeleteTextures(1, &passTex[i]) }
            if passFBO[i] == 0 { glGenFramebuffers(1, &passFBO[i]) }
            passTex[i] = makeRectTexture()
            glTexImage2D(RECT, 0, GL_RGBA8, GLsizei(w), GLsizei(h), 0, E(GL_BGRA), E(GL_UNSIGNED_INT_8_8_8_8_REV), nil)
            glBindFramebuffer(E(GL_FRAMEBUFFER), passFBO[i])
            glFramebufferTexture2D(E(GL_FRAMEBUFFER), E(GL_COLOR_ATTACHMENT0), RECT, passTex[i], 0)
        }
        passW = w; passH = h
    }

    private func compileIfNeeded() {
        lock.lock(); let body = pendingSource; pendingSource = nil; lock.unlock()
        guard let body else { return }
        do {
            let p = try link(HoleLayer.prelude + body + HoleLayer.epilogue)
            if program != 0 { glDeleteProgram(program) }
            program = p
            loc = [:]
            if composite == 0 { composite = try link(HoleLayer.compositeSource) }
            if vao == 0 { glGenVertexArrays(1, &vao) }
            log("shader compiled")
        } catch {
            // Keep the last program that worked; a half-saved tuner edit should not blank the hole.
            log("shader did not compile, keeping the previous one: \(error.localizedDescription)")
        }
    }

    private func link(_ fragment: String) throws -> GLuint {
        let vs = try compile(E(GL_VERTEX_SHADER), HoleLayer.vertexSource)
        let fs = try compile(E(GL_FRAGMENT_SHADER), fragment)
        let p = glCreateProgram()
        glAttachShader(p, vs); glAttachShader(p, fs)
        glLinkProgram(p)
        glDeleteShader(vs); glDeleteShader(fs)
        var ok: GLint = 0
        glGetProgramiv(p, E(GL_LINK_STATUS), &ok)
        if ok == 0 {
            var buf = [GLchar](repeating: 0, count: 4096)
            glGetProgramInfoLog(p, 4096, nil, &buf)
            glDeleteProgram(p)
            throw NSError(domain: "overlay", code: 2, userInfo: [NSLocalizedDescriptionKey: "link: " + String(cString: buf)])
        }
        return p
    }

    private func compile(_ type: GLenum, _ source: String) throws -> GLuint {
        let sh = glCreateShader(type)
        source.withCString { p in
            var ptr: UnsafePointer<GLchar>? = p
            glShaderSource(sh, 1, &ptr, nil)
        }
        glCompileShader(sh)
        var ok: GLint = 0
        glGetShaderiv(sh, E(GL_COMPILE_STATUS), &ok)
        if ok == 0 {
            var buf = [GLchar](repeating: 0, count: 8192)
            glGetShaderInfoLog(sh, 8192, nil, &buf)
            glDeleteShader(sh)
            throw NSError(domain: "overlay", code: 3, userInfo: [NSLocalizedDescriptionKey: String(cString: buf)])
        }
        return sh
    }
}
