// the generated wa/whatsapp-wasm.user.js in a context without WebAssembly: a small module (add of two i32) instantiates and runs
'use strict';
const fs = require('fs'), path = require('path'), vm = require('vm'), assert = require('assert');
const source = fs.readFileSync(path.join(__dirname, '..', 'wa', 'whatsapp-wasm.user.js'), 'utf8');
const context = { console: { log() {} }, Promise, Uint8Array, ArrayBuffer, DataView, Object, Error, TypeError, Math, JSON, String, Number,
                  Array, Map, Set, Symbol, Reflect, BigInt, BigInt64Array, BigUint64Array, Int32Array, Float32Array, Float64Array, Uint32Array,
                  Int8Array, Int16Array, Uint16Array, Uint8ClampedArray, TextDecoder, TextEncoder, Function, RangeError, WeakMap };
vm.createContext(context);
vm.runInContext('delete globalThis.WebAssembly; globalThis.self = globalThis;', context);
vm.runInContext(source, context);
assert.ok(vm.runInContext('typeof WebAssembly', context) === 'object', 'no WebAssembly after the script');
const add = new Uint8Array([0,97,115,109,1,0,0,0,1,7,1,96,2,127,127,1,127,3,2,1,0,7,7,1,3,97,100,100,0,0,10,9,1,7,0,32,0,32,1,106,11]);
(context.bytes = add, vm.runInContext('WebAssembly.instantiate(bytes)', context)).then(({ instance }) => {
    assert.strictEqual(instance.exports.add(2, 40), 42);
    console.log('wa wasm script: polywasm instantiates and runs a module without a native WebAssembly');
}).catch((e) => { console.error(e); process.exit(1); });
