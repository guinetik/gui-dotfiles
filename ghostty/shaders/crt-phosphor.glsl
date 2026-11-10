// crt-phosphor.glsl - a subtle phosphor CRT pass for Ghostty.
//
// Three effects, all tuned to stay out of the way of reading code:
//   glow       bright pixels bleed a little light into their neighbours,
//              so the phosphor greens in starship.toml read as emitted light
//   scanlines  faint, locked to device pixels so they stay crisp on Retina
//   vignette   gentle falloff toward the corners
//
// No curvature (it misaligns the mouse with the text) and no flicker.
// Static, so `custom-shader-animation = false` costs nothing between frames.
// If the screen ever goes black, comment out custom-shader in ghostty/config.

const float GLOW_STRENGTH  = 0.35;  // 0 disables bloom
const float GLOW_RADIUS    = 2.5;   // in pixels
const float GLOW_THRESHOLD = 0.35;  // brightness where glow starts
const float SCANLINE_DEPTH = 0.06;  // 0 disables scanlines
const float VIGNETTE       = 0.35;  // 0 disables vignette

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 uv = fragCoord / iResolution.xy;
    vec4 base = texture(iChannel0, uv);

    // 8-tap ring around the pixel, keeping only the bright samples.
    vec2 px = 1.0 / iResolution.xy;
    vec3 glow = vec3(0.0);
    for (int i = 0; i < 8; i++) {
        float a = 6.2831853 * float(i) / 8.0;
        vec3 s = texture(iChannel0, uv + vec2(cos(a), sin(a)) * px * GLOW_RADIUS).rgb;
        glow += s * smoothstep(GLOW_THRESHOLD, 1.0, max(s.r, max(s.g, s.b)));
    }
    vec3 col = base.rgb + (glow / 8.0) * GLOW_STRENGTH;

    // Period of two device pixels: one bright row, one dim.
    col *= (1.0 - SCANLINE_DEPTH) + SCANLINE_DEPTH * sin(fragCoord.y * 3.14159265);

    vec2 d = uv - 0.5;
    col *= 1.0 - dot(d, d) * VIGNETTE;

    // Keep the source alpha so background-opacity still works under the shader.
    fragColor = vec4(col, base.a);
}
