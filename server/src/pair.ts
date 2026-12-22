import { devices, newCode, removeDevice, spaced } from './devices.ts';

// bun src/pair.ts              a code to pair one more phone with
// bun src/pair.ts list         the phones that are paired
// bun src/pair.ts remove <id>  one that is lost, or not used any more
const [what, id] = process.argv.slice(2);
const when = (at: number | null) => (at ? new Date(at).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' }) : 'never');

if (!what) {
  console.log(`Enter ${spaced(newCode().code)} in Cue on the new phone within ten minutes.`);
} else if (what === 'list') {
  const all = devices();
  console.log(all.length ? all.map((d) => `${d.id}  ${d.name}, paired ${when(d.at)}, last seen ${when(d.seen)}`).join('\n') : 'No phone is paired.');
} else if (what === 'remove' && id) {
  try {
    removeDevice(id);
    console.log('Removed. It can’t get in any more.');
  } catch (e) {
    console.error((e as Error).message);
    process.exit(1);
  }
} else {
  console.error('Usage: bun src/pair.ts [list | remove <id>]');
  process.exit(1);
}
