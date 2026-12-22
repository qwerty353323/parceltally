// File/stdin adapter only: keep JSON numbers and duplicate keys untouched.
// Exit 0 = Balanced, 1 = valid but needs review, 2 = no usable report.
import { createReadStream } from 'node:fs';
import { audit, review } from '../_build/js/release/build/bridge/bridge.js';

const usage = 'node tools/audit.mjs [--review] [--pretty] [--] [FILE|-]';
const limit = 524288;
function options(args) {
  const opts = { details: false, pretty: false };
  let positional = false;
  for (const arg of args) {
    if (!positional && arg === '--') positional = true;
    else if (!positional && arg === '--review') opts.details = true;
    else if (!positional && arg === '--pretty') opts.pretty = true;
    else if (!positional && arg === '--help') return { help: true };
    else if (!positional && arg.startsWith('-') && arg !== '-') return null;
    else if (opts.file !== undefined) return null;
    else opts.file = arg;
  }
  return opts;
}

// Reject invalid UTF-8. Bound decoded UTF-16 units, not bytes. TextDecoder
// handles split multibyte characters and removes one file-leading UTF-8 BOM.
async function read(file) {
  const stream = file === '-' ? process.stdin : createReadStream(file);
  const decoder = new TextDecoder('utf-8', { fatal: true });
  let raw = '';
  for await (const buffer of stream) {
    raw += decoder.decode(buffer, { stream: true });
    if (raw.length > limit) return null;
  }
  return raw + decoder.decode();
}

function emit(result, pretty, code) {
  process.stdout.write(JSON.stringify(result, null, pretty ? 2 : undefined) + '\n');
  process.exitCode = code;
}

async function main(args) {
  const opts = options(args);
  if (opts?.help) {
    console.log(usage);
    console.log('Read one UTF-8 batch; use --review for blockers and receipt support.');
    console.log('Exit: 0 balanced; 1 mismatch or conflict; 2 invalid input or usage.');
    return;
  }
  if (!opts || (opts.file === undefined && process.stdin.isTTY)) {
    console.error('Usage: ' + usage);
    process.exitCode = 2;
    return;
  }
  let input;
  try {
    input = await read(opts.file ?? '-');
  } catch (error) {
    const code = error.code === 'ERR_ENCODING_INVALID_ENCODED_DATA' ? 'InvalidUtf8' : 'ReadFailed';
    return emit({ error: code }, opts.pretty, 2);
  }
  if (input === null) return emit({ error: 'InputTooLong' }, opts.pretty, 2);
  const result = JSON.parse((opts.details ? review : audit)(input));
  if ('error' in result) return emit(result, opts.pretty, 2);
  const report = opts.details ? result.report : result;
  emit(result, opts.pretty, report.verdict === 'Balanced' ? 0 : 1);
}

await main(process.argv.slice(2));
