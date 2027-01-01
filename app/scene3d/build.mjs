// src/main.js を 1 つにまとめて、app/web/scene/ に置く。
import {build} from 'esbuild';
import {copyFileSync, mkdirSync} from 'node:fs';

const out = '../web/scene/';
mkdirSync(`${out}draco`, {recursive: true});
for (const f of ['draco_decoder.wasm', 'draco_wasm_wrapper.js']) {
  copyFileSync(`node_modules/three/examples/jsm/libs/draco/gltf/${f}`, `${out}draco/${f}`);
}
await build({
  entryPoints: ['src/main.js'], outfile: `${out}scene.js`, bundle: true, minify: true,
  format: 'iife', target: 'es2022', legalComments: 'linked',
  define: {'import.meta.url': 'document.baseURI'},
});
