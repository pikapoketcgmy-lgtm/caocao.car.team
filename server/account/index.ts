// Caocao Car Team: deleting an account from inside the app.
//   POST /account/delete  {confirm:"DELETE"}  -> {deleted:true}   (logged in) deletes the caller's own account, and only that
//   POST /account/files                       -> {left}           (logged in) removes files of accounts that are already deleted
// What is deleted, what is kept and what stands in the way is decided by the database (db/account-delete.sql); the photos
// lie outside it, so they are removed here right after. Should that fail, they stay on the database's list and go the next
// time anyone deletes an account or an admin opens the admin page.
import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
// Only the company's own website may call this from a browser.
const SITES = ["https://caocaocarteam.com", "https://www.caocaocarteam.com"];
const WHY = ["RIDE", "PAYMENT", "ADMIN"];

async function clearFiles(): Promise<number> {
  const list = await admin.rpc("account_files_left");
  if (list.error) { console.error("account files: list failed", list.error.message); return -1; }
  const by: Record<string, string[]> = {};
  for (const f of (list.data ?? []) as { bucket: string; name: string }[]) (by[f.bucket] ??= []).push(f.name);
  let left = 0;
  for (const bucket of Object.keys(by)) {
    const gone = await admin.storage.from(bucket).remove(by[bucket]);
    const noted = gone.error ? gone : await admin.rpc("account_files_gone", { p_bucket: bucket, p_names: by[bucket] });
    if (noted.error) { left += by[bucket].length; console.error("account files: not removed yet", bucket, by[bucket].length, noted.error.message); }
  }
  return left;
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("Origin") ?? "";
  const cors: Record<string, string> = {
    "Access-Control-Allow-Origin": SITES.includes(origin) ? origin : SITES[0],
    "Vary": "Origin",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
  };
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });
  try {
    if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
    const path = new URL(req.url).pathname.replace(/\/+$/, "");
    if (req.method !== "POST" || !/\/(delete|files)$/.test(path)) return json({ error: "NOT_FOUND" }, 404);
    const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
    const who = token ? await admin.auth.getUser(token) : null;
    if (!who || who.error || !who.data.user) return json({ error: "LOGIN" }, 401);
    if (path.endsWith("/files")) return json({ left: await clearFiles() });

    const input = await req.json().catch(() => ({}));
    if (input?.confirm !== "DELETE") return json({ error: "CONFIRM" }, 400);
    const done = await admin.rpc("account_close_self", { p_user: who.data.user.id });
    if (done.error) {
      const why = /^CLOSE_([A-Z]+)$/.exec(done.error.message ?? "")?.[1] ?? "";
      if (WHY.includes(why)) return json({ error: why }, 409);
      console.error("account delete failed", done.error.code ?? "", done.error.message);
      return json({ error: "SERVER" }, 500);
    }
    // the account is gone from here on: whatever happens to the files must not look like a failure to the person
    const left = await clearFiles().catch((e) => { console.error("account files failed", String((e as Error)?.message ?? e)); return -1; });
    console.log("account deleted, files left", left);
    return json({ deleted: true });
  } catch (e) {
    console.error("account failed", String((e as Error)?.message ?? e));
    return json({ error: "SERVER" }, 500);
  }
});
