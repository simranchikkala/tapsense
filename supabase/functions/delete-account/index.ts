// supabase/functions/delete-account/index.ts
//
// Deletes the signed-in user's data and their login. Called from
// Settings → Danger Zone → "Delete account".
//
// Needs no extra secrets: SUPABASE_URL, SUPABASE_ANON_KEY and
// SUPABASE_SERVICE_ROLE_KEY are provided to every Edge Function.
//
// If you add a new table that stores user data, add it to TABLES below.

import { createClient } from "npm:@supabase/supabase-js@2";

// [table, column holding the user's id] — children first, profiles last.
const TABLES: Array<[string, string]> = [
  ["wallet_events", "user_id"],
  ["wallet_notifications", "user_id"],
  ["transactions", "user_id"],
  ["goals", "user_id"],
  ["categories", "user_id"],
  ["wallets", "user_id"],
  ["profiles", "id"],
];

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "POST only" });

  const url = Deno.env.get("SUPABASE_URL")!;
  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.replace(/^Bearer\s+/i, "");

  // 1. Who is asking? (uses their own token — can only ever be themselves)
  const asUser = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!);
  const { data: { user }, error: authErr } = await asUser.auth.getUser(token);
  if (authErr || !user) return json(401, { error: "Not signed in" });

  // 2. Delete their rows with the service role (bypasses RLS).
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });

  const problems: string[] = [];
  for (const [table, col] of TABLES) {
    const { error } = await admin.from(table).delete().eq(col, user.id);
    // 42P01 = table missing, 42703 = column missing → skip, not fatal
    if (error && !["42P01", "42703"].includes(error.code ?? "")) {
      problems.push(`${table}: ${error.message}`);
    }
  }
  if (problems.length) {
    console.error(`delete-account ${user.id}:`, problems);
    return json(500, { error: "Could not delete all data", problems });
  }

  // 3. Delete the login itself.
  const { error: delErr } = await admin.auth.admin.deleteUser(user.id);
  if (delErr) {
    console.error(`delete-account ${user.id}: deleteUser`, delErr.message);
    return json(500, { error: delErr.message });
  }

  console.log(`delete-account: deleted ${user.id}`);
  return json(200, { deleted: true });
});