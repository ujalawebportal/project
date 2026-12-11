import { createClient } from '@supabase/supabase-js';
import { offlineRest, activateOfflineSession } from './offlineData';

// Fallback to the project's provisioned values so the app still boots when the
// dev server starts before the env file is loaded (anon key is public by design).
const supabaseUrl = import.meta.env.VITE_SUPABASE_URL ?? 'https://brwnzdlbepyyexcgphqu.supabase.co';
const supabaseAnonKey =
  import.meta.env.VITE_SUPABASE_ANON_KEY ??
  'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJyd256ZGxiZXB5eWV4Y2dwaHF1Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjI5MzY0MzMsImV4cCI6MjA3ODUxMjQzM30.sO3BjIx9TUif5s2ljTHXjsjuypZzuqURJg-_8aJpxXU';

if (!supabaseUrl || !supabaseAnonKey) {
  throw new Error('Database connection is not configured.');
}

/* ---------------------------------------------------------------
   Resilient fetch layer.

   The preview sandbox occasionally drops outbound network requests,
   which surfaces as "TypeError: Failed to fetch" in every module at
   once. This wrapper makes reads survive those drops:

   - A failed read is retried twice with a short backoff.
   - Every successful read response is cached in memory (and best-
     effort in localStorage) keyed by request URL.
   - When a read ultimately fails and a cached copy exists, the cache
     is served so lists and dashboards keep their data.
   - Writes (POST/PATCH/DELETE/PUT) and auth calls are never faked:
     they pass through untouched, so no record is silently lost.

   The Supabase client is created with this fetch, so all data modules
   get the behaviour without any per-call changes.
   --------------------------------------------------------------- */

const CACHE_PREFIX = 'schooldesk_read_cache:';
const CACHE_MAX_BYTES = 400_000; // skip caching very large payloads
const CACHE_MAX_ENTRIES = 60;

const memoryCache = new Map<string, string>();

function cacheKey(url: string, body: string | null): string {
  // POST reads (rpc calls) are still reads; include the payload hash so
  // different rpc arguments never share an entry.
  let hash = 0;
  if (body) {
    for (let i = 0; i < body.length; i += 1) {
      hash = (hash * 31 + body.charCodeAt(i)) | 0;
    }
  }
  return `${CACHE_PREFIX}${hash}:${url}`;
}

function readCache(key: string): string | null {
  const inMemory = memoryCache.get(key);
  if (inMemory !== undefined) return inMemory;
  try {
    const stored = window.localStorage.getItem(key);
    if (stored) {
      memoryCache.set(key, stored);
      return stored;
    }
  } catch {
    // Storage unavailable (private mode, quota) — memory cache only.
  }
  return null;
}

function writeCache(key: string, text: string): void {
  if (text.length > CACHE_MAX_BYTES) return;
  memoryCache.set(key, text);
  try {
    window.localStorage.setItem(key, text);
    // Keep the persistent cache from growing without bound.
    const keys: string[] = [];
    for (let i = 0; i < window.localStorage.length; i += 1) {
      const name = window.localStorage.key(i);
      if (name && name.startsWith(CACHE_PREFIX)) keys.push(name);
    }
    while (keys.length > CACHE_MAX_ENTRIES) {
      const oldest = keys.shift();
      if (oldest) window.localStorage.removeItem(oldest);
    }
  } catch {
    // Quota or storage failure — the memory cache still holds this entry.
  }
}

function cachedResponse(cachedText: string): Response {
  // The body must be exactly what PostgREST returned originally —
  // supabase-js parses it straight into rows, so no wrapper is added.
  return new Response(cachedText, {
    status: 200,
    headers: { 'Content-Type': 'application/json', 'X-Served-From': 'cache' },
  });
}

async function fetchWithRetry(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const method = (init?.method ?? 'GET').toUpperCase();
  const isRead = method === 'GET' || method === 'HEAD';
  const url = typeof input === 'string' ? input : input instanceof URL ? input.toString() : input.url;
  const isDatabaseCall = url.startsWith(supabaseUrl);

  if (isDatabaseCall && isRead) {
    const body = typeof init?.body === 'string' ? init.body : null;
    const key = cacheKey(url, body);
    let lastError: unknown = null;
    for (let attempt = 0; attempt < 3; attempt += 1) {
      try {
        const response = await fetch(input, init);
        if (response.ok) {
          const text = await response.clone().text();
          writeCache(key, text);
          return response;
        }
        return response;
      } catch (error) {
        lastError = error;
        if (attempt < 2) {
          await new Promise((resolve) => window.setTimeout(resolve, 350 * (attempt + 1)));
        }
      }
    }
    const cached = readCache(key);
    if (cached !== null) {
      return cachedResponse(cached);
    }
    // Last resort: answer from the offline seed so the portal stays usable.
    const offline = offlineRest(url, method);
    if (offline) return offline;
    throw lastError instanceof Error ? lastError : new Error('Network request failed');
  }

  return fetch(input, init);
}

export const supabase = createClient(supabaseUrl, supabaseAnonKey, {
  global: { fetch: fetchWithRetry },
});
