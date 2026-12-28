// Neutral tone mapping of Khronos: colours below 0.76 keep their hue and contrast.
fn tone(colour : vec3<f32>) -> vec3<f32> {
  let low = min(colour.r, min(colour.g, colour.b));
  let c = colour - select(0.04, low - 6.25 * low * low, low < 0.08);
  let peak = max(c.r, max(c.g, c.b));
  if (peak < 0.76) {
    return c;
  }
  let squeezed = 1.0 - 0.0576 / (peak - 0.52);
  let grey = 1.0 - 1.0 / (0.15 * (peak - squeezed) + 1.0);
  return mix(c * squeezed / peak, vec3<f32>(squeezed), grey);
}
