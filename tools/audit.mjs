// File/stdin adapter only: keep JSON numbers and duplicate keys untouched.
// Exit 0 = Balanced, 1 = valid but needs review, 2 = no usable report.
import { createReadStream } from 'node:fs';
import { audit, review, review_with_plan, preview_update } from '../_build/js/release/build/bridge/bridge.js';

const usage = 'node tools/audit.mjs [--review | --plan] [--append RECEIPTS] [--pretty] [--] [FILE|-]';
const limit = 524288;
function options(args) {
  const opts = { details: false, pretty: false };
  let positional = false;
  for (let i = 0; i < args.length; i++) {
    const arg = args[i];
    if (!positional && arg === '--') positional = true;
    else if (!positional && arg === '--review') opts.details = true;
    else if (!positional && arg === '--plan') opts.plan = true;
    else if (!positional && arg === '--append') {
      const next = args[++i];
      if (!next || opts.append !== undefined || (next.startsWith('-') && next !== '-')) return null;
      opts.append = next;
    }
    else if (!positional && arg === '--pretty') opts.pretty = true;
    else if (!positional && arg === '--help') return { help: true };
    else if (!positional && arg.startsWith('-') && arg !== '-') return null;
    else if (opts.file !== undefined) return null;
    else opts.file = arg;
  }
  if (opts.append === '-' && (opts.file ?? '-') === '-') return null;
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
    console.log('Usage: ' + usage);
    console.log('Read one UTF-8 batch; use --review for blockers and receipt support.');
    console.log('--plan includes the review and questions for disputed parcels. --append implies --plan and adds changes from a separate receipt array.');
    console.log('Use - for stdin on at most one input. Neither file is changed.');
    console.log('Exit: 0 balanced; 1 mismatch or conflict; 2 invalid input or usage.');
    return;
  }
  if (!opts || ((!opts.file || opts.file === '-' || opts.append === '-') && process.stdin.isTTY)) {
    console.error('Usage: ' + usage);
    process.exitCode = 2;
    return;
  }
  const append = opts.append !== undefined;
  let source = 'prior';
  let prior, incoming;
  try {
    prior = await read(opts.file ?? '-');
    if (append && prior !== null) {
      source = 'incoming';
      incoming = await read(opts.append);
    }
  } catch (error) {
    const code = error.code === 'ERR_ENCODING_INVALID_ENCODED_DATA' ? 'InvalidUtf8' : 'ReadFailed';
    return emit(append ? { error: code, source } : { error: code }, opts.pretty, 2);
  }
  if (prior === null || incoming === null) {
    const error = 'InputTooLong';
    return emit(append ? { error, source } : { error }, opts.pretty, 2);
  }
  const invoke = opts.plan ? review_with_plan : opts.details ? review : audit;
  const result = JSON.parse(append ? preview_update(prior, incoming) : invoke(prior));
  if ('error' in result) return emit(result, opts.pretty, 2);
  const report = result.report ?? result;
  emit(result, opts.pretty, report.verdict === 'Balanced' ? 0 : 1);
}

await main(process.argv.slice(2));
