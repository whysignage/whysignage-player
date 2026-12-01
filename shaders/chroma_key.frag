#version 460 core
#include <flutter/runtime_effect.glsl>

// ImageFilter.shader requires uSize first (float indices 0, 1) and sampler2D uTexture.
uniform vec2 uSize;
uniform vec3 uKeyColor;   // float indices 2, 3, 4 (normalized 0..1 RGB)
uniform float uTolerance; // float index 5 (0..1)
uniform float uSoftness;  // float index 6 (0..0.5)
uniform sampler2D uTexture;

out vec4 fragColor;

vec2 toCbCr(vec3 c) {
  float cb = -0.1146 * c.r - 0.3854 * c.g + 0.5000 * c.b;
  float cr =  0.5000 * c.r - 0.4542 * c.g - 0.0458 * c.b;
  return vec2(cb, cr);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  vec4 texel = texture(uTexture, uv);
  vec4 result = vec4(0.0);

  if (texel.a > 0.0001) {
    // Un-premultiply color before computing chroma distance.
    vec3 rgb = texel.rgb / texel.a;

    vec2 keyCbCr = toCbCr(uKeyColor);
    vec2 pixCbCr = toCbCr(rgb);
    float keySaturation = length(keyCbCr);
    float chromaDist = length(pixCbCr - keyCbCr);
    float rgbDist = length(rgb - uKeyColor) / 1.7320508;

    // Saturated colors (greenscreen/bluescreen) rely primarily on YCbCr chroma for uneven lighting resilience.
    float satWeight = smoothstep(0.02, 0.12, keySaturation);
    float dist = mix(rgbDist, chromaDist * 1.45, satWeight);

    float tol = clamp(uTolerance, 0.0, 1.0);
    float soft = max(0.001, clamp(uSoftness, 0.0, 0.5));
    float mask = smoothstep(tol, tol + soft, dist);

    // Subtle greenscreen/bluescreen edge spill suppression in transition zone.
    if (mask < 0.98 && satWeight > 0.25) {
      float avg = (rgb.r + rgb.b) * 0.5;
      if (uKeyColor.g >= uKeyColor.r && uKeyColor.g >= uKeyColor.b && rgb.g > avg) {
        rgb.g = mix(rgb.g, avg, (1.0 - mask) * 0.65);
      } else if (uKeyColor.b >= uKeyColor.r && uKeyColor.b >= uKeyColor.g) {
        float rbAvg = (rgb.r + rgb.g) * 0.5;
        if (rgb.b > rbAvg) {
          rgb.b = mix(rgb.b, rbAvg, (1.0 - mask) * 0.65);
        }
      }
    }

    float outAlpha = texel.a * mask;
    result = vec4(rgb * outAlpha, outAlpha);
  }

  fragColor = result;
}
