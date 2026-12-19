// Thin, dark-red privacy glow for windows excluded from capture. The native
// border is preserved so focused windows retain Umbriel's regular focus color.
vec4 border(vec2 uv) {
  float distance_from_edge = max(umbriel_border_distance(uv), 0.0);
  float ring = umbriel_sample(uv).a;
  float angle = atan(uv.y - 0.5, uv.x - 0.5);
  float wave = 0.5 + 0.5 * sin(angle * 3.0 - umbriel_time * 1.4);
  float glow = exp(-distance_from_edge / 4.0) * (0.55 + 0.45 * wave);
  vec4 native = umbriel_sample(uv);
  // Generated from [colors.border].unfocused in noctalia.toml.
  const vec4 capture_glow_color = vec4(0.313725, 0.266667, 0.247059, 1.000000);
  vec4 dark_red = capture_glow_color;
  float outside_ring = 1.0 - ring;
  vec4 red_glow = dark_red * glow * outside_ring;
  return vec4(native.rgb + red_glow.rgb, max(native.a, red_glow.a));
}
