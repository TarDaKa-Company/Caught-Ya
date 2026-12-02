// cleanup-photos: deletes photo files that must not be kept (R27, R28),
// then the expired room rows. Called by pg_cron every 15 minutes and by
// _end_session when a session finishes. See migration ..._photo_cleanup.sql.
//
// Auth: the caller sends `x-cleanup-secret`, matching the CLEANUP_SECRET
// function secret (and the `cleanup_secret` Vault entry the database uses).

import { createClient } from "npm:@supabase/supabase-js@2.49.1";

const BATCH = 100; // Storage remove() limit per call
const MAX_ROUNDS = 20; // at most 2,000 files per run; the next run continues

Deno.serve(async (req) => {
  const secret = Deno.env.get("CLEANUP_SECRET");
  if (!secret || req.headers.get("x-cleanup-secret") !== secret) {
    return new Response("forbidden", { status: 403 });
  }

  const db = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false } },
  );

  const deleted: Record<string, number> = {};
  let total = 0;

  for (let round = 0; round < MAX_ROUNDS; round++) {
    const { data, error } = await db.rpc("photos_to_delete", { p_limit: BATCH });
    if (error) return json({ error: error.message, deleted, total }, 500);
    if (!data || data.length === 0) break;

    const names = (data as { name: string; reason: string }[]).map((r) => r.name);
    const { data: removed, error: removeError } = await db.storage.from("snaps").remove(names);
    if (removeError) return json({ error: removeError.message, deleted, total }, 500);

    for (const r of data as { name: string; reason: string }[]) {
      deleted[r.reason] = (deleted[r.reason] ?? 0) + 1;
    }
    total += removed?.length ?? 0;
    if (data.length < BATCH) break;
  }

  const { data: rooms, error: roomsError } = await db.rpc("delete_expired_rooms");
  if (roomsError) return json({ error: roomsError.message, deleted, total }, 500);

  return json({ deleted, total, rooms_deleted: rooms });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
