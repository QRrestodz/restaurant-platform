// Wraps a 256x256 PNG into a Windows .ico file (PNG-compressed icon, supported since Vista).
// Usage: node tools/make-ico.mjs <input-256.png> <output.ico>
import fs from 'node:fs';

const [, , inFile, outFile] = process.argv;
if (!inFile || !outFile) {
  console.error('usage: node tools/make-ico.mjs <input-256.png> <output.ico>');
  process.exit(1);
}
const png = fs.readFileSync(inFile);
const sig = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
if (png.length < 24 || !png.subarray(0, 8).equals(sig)) {
  console.error('input is not a PNG file: ' + inFile);
  process.exit(1);
}
const w = png.readUInt32BE(16);
const h = png.readUInt32BE(20);
if (w !== 256 || h !== 256) {
  console.error('input PNG must be 256x256 (got ' + w + 'x' + h + ')');
  process.exit(1);
}
const header = Buffer.alloc(6);
header.writeUInt16LE(0, 0);   // reserved
header.writeUInt16LE(1, 2);   // type: icon
header.writeUInt16LE(1, 4);   // one image
const entry = Buffer.alloc(16);
entry.writeUInt8(0, 0);       // width 256 -> 0
entry.writeUInt8(0, 1);       // height 256 -> 0
entry.writeUInt8(0, 2);       // palette size
entry.writeUInt8(0, 3);       // reserved
entry.writeUInt16LE(1, 4);    // color planes
entry.writeUInt16LE(32, 6);   // bits per pixel
entry.writeUInt32LE(png.length, 8);
entry.writeUInt32LE(22, 12);  // offset = 6 + 16
fs.writeFileSync(outFile, Buffer.concat([header, entry, png]));
console.log('ico written: ' + outFile + ' (' + (22 + png.length) + ' bytes)');
