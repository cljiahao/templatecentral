import pino from 'pino';

const redact = [
  'password',
  '*.password',
  'token',
  '*.token',
  'accessToken',
  'refreshToken',
  'authorization',
  'req.headers.authorization',
  'req.headers.cookie',
  'res.headers["set-cookie"]',
];

function createLogger() {
  return pino({
    level: process.env.LOG_LEVEL ?? 'info',
    redact,
    ...(process.env.NODE_ENV !== 'production' && {
      transport: {
        target: 'pino-pretty',
        options: { colorize: true, singleLine: true },
      },
    }),
  });
}

const globalForLogger = globalThis as unknown as {
  __logger?: ReturnType<typeof createLogger>;
};

export const logger = globalForLogger.__logger ?? createLogger();

if (process.env.NODE_ENV !== 'production') globalForLogger.__logger = logger;
