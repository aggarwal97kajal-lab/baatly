import { AsyncLocalStorage } from 'node:async_hooks';

/** What every log line of one request shares. `user` is the id, never the phone number. */
export type LogCtx = { rid: string; route?: string; user?: string };
export const logCtx = new AsyncLocalStorage<LogCtx>();

type Level = 'info' | 'warn' | 'error';

/**
 * One JSON object per line, so logs can be searched by field.
 * Never pass message bodies, codes, tokens, names or phone numbers.
 */
function write(level: Level, msg: string, fields: Record<string, unknown> = {}) {
  const line: Record<string, unknown> = { level, msg, ...logCtx.getStore(), ...fields };
  if (fields.err instanceof Error) {
    line.err = fields.err.message;
    line.stack = fields.err.stack?.split('\n').slice(0, 8).join('\n');
  } else if (fields.err !== undefined) line.err = String(fields.err);
  console[level === 'info' ? 'log' : level](JSON.stringify(line));
}

export const log = {
  info: (msg: string, f?: Record<string, unknown>) => write('info', msg, f),
  warn: (msg: string, f?: Record<string, unknown>) => write('warn', msg, f),
  error: (msg: string, f?: Record<string, unknown>) => write('error', msg, f),
};
