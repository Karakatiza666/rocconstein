// The pipelines of `Stage.kit` that never draw. The bind groups of the stage are made from their
// layouts.
@vertex
fn vertex() -> @builtin(position) vec4<f32> {
  return vec4<f32>(0.0, 0.0, 0.0, 1.0);
}
