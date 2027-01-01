// 地理院の最適化ベクトルタイル。

import {VectorTile} from '@mapbox/vector-tile';
import {PbfReader} from 'pbf';
import {GSI, ask} from './dem.js';

const cache = new Map();
export function mapTile(z, x, y) {
  const key = `${z}/${x}/${y}`;
  if (!cache.has(key)) {
    if (cache.size > 300) for (const k of [...cache.keys()].slice(0, 100)) cache.delete(k);
    cache.set(key, ask(`${GSI}optimal_bvmap-v1/${key}.pbf`,
        async r => new VectorTile(new PbfReader(new Uint8Array(await r.arrayBuffer())))));
  }
  return cache.get(key);
}
