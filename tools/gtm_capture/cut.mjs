#!/usr/bin/env node
// Cuts the raw Movie Maker AVI of one capture session into clips, one per shot that has start and end cues.
//   node tools/gtm_capture/cut.mjs <dest_dir with cues.json> <raw.avi> <out_dir> [shot ...]
// H.264 MP4, 1920x1080, 60 fps, yuv420p (BT.709, TV range), CRF 16, preset slow, AAC audio, +faststart.
import fs from 'fs';
import { execFileSync } from 'child_process';
const [dest, avi, outDir, ...only] = process.argv.slice(2);
const cues = JSON.parse(fs.readFileSync(dest + '/cues.json', 'utf8'));
const at = Object.fromEntries(cues.cues.map(c => [c.name, c.frame]));
fs.mkdirSync(outDir, { recursive: true });
for (const name of new Set(cues.cues.map(c => c.name.split(':')[0]))) {
  const a = at[name + ':start'], b = at[name + ':end'];
  if (a === undefined || b === undefined || (only.length && !only.includes(name))) continue;
  const out = outDir + '/' + name + '.mp4';
  execFileSync('ffmpeg', ['-y', '-loglevel', 'error', '-ss', (a / 60).toFixed(4), '-i', avi, '-t', ((b - a) / 60).toFixed(4),
    '-vf', 'scale=in_color_matrix=bt601:in_range=full:out_color_matrix=bt709:out_range=tv,format=yuv420p', '-r', '60',
    '-c:v', 'libx264', '-preset', 'slow', '-crf', '16', '-pix_fmt', 'yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709',
    '-color_trc', 'bt709', '-color_range', 'tv', '-c:a', 'aac', '-b:a', '192k', '-movflags', '+faststart', out], { stdio: 'inherit' });
  const marks = cues.marks.filter(m => m.shot === name && m.frame >= a && m.frame <= b).map(m => ((m.frame - a) / 60).toFixed(2) + 's ' + m.label);
  console.log(out, ((b - a) / 60).toFixed(2) + ' s', marks.length ? '\n  ' + marks.join('\n  ') : '');
}
