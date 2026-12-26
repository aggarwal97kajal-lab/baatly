declare module '*.wasm' {
  const m: WebAssembly.Module;
  export default m;
}
declare module 'node:async_hooks' {
  export class AsyncLocalStorage<T> {
    run<R>(store: T, fn: () => R): R;
    getStore(): T | undefined;
  }
}
