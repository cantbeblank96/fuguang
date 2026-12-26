#include <flutter/runtime_effect.glsl>
precision highp float;
uniform vec2 uSize;
uniform vec2 uView;
uniform float uPortrait;
uniform sampler2D uPhoto;
uniform sampler2D uMap;
uniform sampler2D uBack;
out vec4 fragColor;

void main() {
  vec2 p = FlutterFragCoord().xy / uSize;
  if (uPortrait < 0.5) {
    vec2 travel = vec2(0.034, 0.026) * uView;
    vec2 uv = (p - 0.5) * (1.0 - 2.1 * abs(travel)) + 0.5;
    float depth = smoothstep(0.23, 1.0, uv.y);
    fragColor = texture(uPhoto, uv + travel * mix(-0.9, 0.85, depth));
  } else {
    // Uniform overscan keeps both planes in bounds. At rest both UVs are
    // exactly p. Bias the portrait pivot upward to leave space for hair.
    vec2 view = clamp(uView, vec2(-1.0), vec2(1.0));
    float amount = min(1.0, length(view));
    vec2 travel = vec2(0.016, 0.012) * view;
    vec2 nearUV = p + (vec2(0.5, 0.36) - p) * (0.054 * amount) + travel * 0.40;
    vec2 farUV = p + (vec2(0.5) - p) * (0.034 * amount) - travel;
    vec2 map = texture(uMap, nearUV).rg;

    if (uPortrait > 1.5) {
      // Use the original high-resolution background wherever possible.
      // The generated plate replaces only the hole and its narrow fringe.
      vec2 farMask = texture(uMap, farUV).rg;
      vec4 original = texture(uPhoto, farUV);
      float known = smoothstep(0.0, 0.048, farMask.g);
      vec4 back = mix(texture(uBack, farUV), original, known);
      vec4 layers = mix(back, texture(uPhoto, nearUV), map.r);
      fragColor = mix(texture(uPhoto, p), layers, smoothstep(0.0, 0.08, amount));
    } else {
      // Let visible background next to the silhouette follow the subject.
      // smoothstep(0,r,d) <= 1.125*d/r, so this offset stays well inside
      // the available background even at diagonal extremes.
      vec2 delta = farUV - nearUV;
      vec2 aspect = uSize / max(uSize.x, uSize.y);
      float reach = max(0.035, 2.8 * length(delta * aspect));
      float weight = (1.0 - map.r) * smoothstep(0.0, reach, map.g * 0.125);
      fragColor = texture(uPhoto, nearUV + delta * weight);
    }
  }
}
