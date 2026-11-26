import fs from 'node:fs';
import path from 'node:path';

/**
 * Простой структурированный логгер: пишет JSON-строки в консоль и (опционально) в файл.
 * Секреты и тексты сообщений пользователей в лог не попадают.
 */
export function createLogger({ file } = {}) {
  let stream = null;
  if (file) {
    fs.mkdirSync(path.dirname(file), { recursive: true });
    stream = fs.createWriteStream(file, { flags: 'a' });
  }

  const write = (level, msg, fields = {}) => {
    const line = JSON.stringify({ time: new Date().toISOString(), level, msg, ...fields });
    (level === 'error' ? console.error : console.log)(line);
    stream?.write(line + '\n');
  };

  return {
    info: (msg, fields) => write('info', msg, fields),
    warn: (msg, fields) => write('warn', msg, fields),
    error: (msg, fields) => write('error', msg, fields),
    close: () => stream?.end(),
  };
}

export const silentLogger = { info() {}, warn() {}, error() {}, close() {} };
