// An init script for a page whose frames are slower to draw than to send, as with SwiftShader: the next
// frame waits until the GPU has finished the last one. Without it the queue of the GPU grows, and a read
// of the canvas waits for all of it.
export function pace() {
  if (!window.GPUQueue) return;
  let done = Promise.resolve();
  const submit = GPUQueue.prototype.submit;
  GPUQueue.prototype.submit = function (...a) {
    submit.apply(this, a);
    done = this.onSubmittedWorkDone();
  };
  const raf = window.requestAnimationFrame.bind(window);
  window.requestAnimationFrame = (f) => raf((t) => done.then(() => f(t)));
}
