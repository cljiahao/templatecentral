import mongoose from 'mongoose';

// Reads an integer setting. Unset or blank uses the default, anything but a whole number throws.
function readInt(name: string, fallback: number, min: number): number {
  const raw = process.env[name]?.trim();
  if (raw === undefined || raw === '') return fallback;
  const value = /^\d+$/.test(raw) ? Number(raw) : NaN;
  if (!Number.isSafeInteger(value) || value < min) throw new Error(`${name} must be a whole number >= ${min}`);
  return value;
}

function readMongoUrl(): string {
  const url = process.env.MONGODB_URL;
  if (!url) throw new Error('MONGODB_URL environment variable is not defined');
  return url;
}

const MONGODB_URL = readMongoUrl();
const MAX_POOL_SIZE = readInt('MONGODB_MAX_POOL_SIZE', 10, 1);
const MIN_POOL_SIZE = readInt('MONGODB_MIN_POOL_SIZE', 0, 0);
const MAX_IDLE_TIME_MS = readInt('MONGODB_MAX_IDLE_TIME_MS', 60000, 0);
const WAIT_QUEUE_TIMEOUT_MS = readInt('MONGODB_WAIT_QUEUE_TIMEOUT_MS', 10000, 1);

interface MongooseCache {
  conn: typeof mongoose | null;
  promise: Promise<typeof mongoose> | null;
}

const globalForMongoose = globalThis as unknown as { mongoose: MongooseCache };

const cached: MongooseCache = globalForMongoose.mongoose ?? { conn: null, promise: null };

if (!globalForMongoose.mongoose) {
  globalForMongoose.mongoose = cached;
}

export async function connectDB(): Promise<typeof mongoose> {
  if (cached.conn) return cached.conn;

  if (!cached.promise) {
    cached.promise = mongoose.connect(MONGODB_URL, {
      // Fail fast instead of holding a serverless invocation for the 30s default.
      serverSelectionTimeoutMS: 5_000,
      // A small pool avoids exhausting the cluster connection limit as instances scale out.
      maxPoolSize: MAX_POOL_SIZE,
      minPoolSize: MIN_POOL_SIZE,
      maxIdleTimeMS: MAX_IDLE_TIME_MS,
      waitQueueTimeoutMS: WAIT_QUEUE_TIMEOUT_MS,
    });
  }

  try {
    const conn = await cached.promise;
    // Mongoose builds indexes in the background; wait so unique constraints exist before the first write.
    await Promise.all(conn.modelNames().map((name) => conn.model(name).init()));
    cached.conn = conn;
  } catch (error) {
    // Drop the rejected promise so the next request retries instead of failing forever.
    cached.promise = null;
    throw error;
  }
  return cached.conn;
}
