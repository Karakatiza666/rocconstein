// The curve of Khronos PBR Neutral on the largest channel. It scales the three channels alike,
// so a dark colour keeps its hue: Khronos takes the same amount from each channel.
fn tone(colour : vec3<f32>) -> vec3<f32> {
  let low = min(colour.r, min(colour.g, colour.b));
  let bright = max(colour.r, max(colour.g, colour.b));
  let peak = bright - select(0.04, low - 6.25 * low * low, low < 0.08);
  let c = colour * (max(peak, 0.0) / max(bright, 0.000001));
  if (peak < 0.76) {
    return c;
  }
  let squeezed = 1.0 - 0.0576 / (peak - 0.52);
  let grey = 1.0 - 1.0 / (0.15 * (peak - squeezed) + 1.0);
  return mix(c * squeezed / peak, vec3<f32>(squeezed), grey);
}
