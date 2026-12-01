// supabase/functions/gemini/index.ts
//
// Server-side proxy for Gemini so the API key is never shipped in the app.
// The app calls:  supabase.functions.invoke('gemini', body: {...})
//
// Secrets (set once, see IOS_CLAUDE.md → "Release step 1"):
//   supabase secrets set GEMINI_API_KEY=AIza...
//   supabase secrets set GEMINI_MODEL=gemini-3.5-flash-lite   (optional)
//
// Only signed-in TapSense users can call it (JWT is checked twice: by the
// Supabase gateway, and again here with auth.getUser).

import { createClient } from "npm:@supabase/supabase-js@2";

const MAX_BODY_BYTES = 8 * 1024 * 1024; // ~6 MB of audio after base64
const MAX_TOKENS_CAP = 2048;
const ALLOWED_MIME = new Set([
  "audio/wav", "audio/x-wav", "audio/mpeg", "audio/mp4", "audio/aac", "audio/ogg",
]);

const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "POST only" });

  // ── Who is calling? ──────────────────────────────────────────────────────
  const authHeader = req.headers.get("Authorization") ?? "";
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    { global: { headers: { Authorization: authHeader } } },
  );
  const { data: { user }, error: authErr } = await supabase.auth.getUser(
    authHeader.replace(/^Bearer\s+/i, ""),
  );
  if (authErr || !user) return json(401, { error: "Not signed in" });

  // ── Read + check the request ────────────────────────────────────────────
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) return json(413, { error: "Too large" });

  let body: {
    prompt?: string;
    extraParts?: Array<Record<string, unknown>>;
    jsonOutput?: boolean;
    temperature?: number;
    maxTokens?: number;
  };
  try {
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: "Bad JSON" });
  }

  const prompt = (body.prompt ?? "").toString();
  if (!prompt.trim() || prompt.length > 20000) {
    return json(400, { error: "prompt missing or too long" });
  }

  // Only allow inline audio parts (wallet voice notes) — nothing else.
  const extraParts: Array<Record<string, unknown>> = [];
  for (const p of body.extraParts ?? []) {
    const d = (p as { inline_data?: { mime_type?: string; data?: string } })
      .inline_data;
    if (!d || typeof d.data !== "string" || !ALLOWED_MIME.has(d.mime_type ?? "")) {
      return json(400, { error: "Only inline audio parts are allowed" });
    }
    extraParts.push({ inline_data: { mime_type: d.mime_type, data: d.data } });
  }
  if (extraParts.length > 1) return json(400, { error: "One audio file max" });

  const temperature = Math.min(Math.max(Number(body.temperature ?? 0.7), 0), 1);
  const maxTokens = Math.min(
    Math.max(Math.floor(Number(body.maxTokens ?? 1024)), 1),
    MAX_TOKENS_CAP,
  );

  // ── Call Gemini ─────────────────────────────────────────────────────────
  const key = Deno.env.get("GEMINI_API_KEY");
  const model = Deno.env.get("GEMINI_MODEL") || "gemini-3.5-flash-lite";
  if (!key) return json(500, { error: "GEMINI_API_KEY not set on server" });

  const res = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": key },
      body: JSON.stringify({
        contents: [{ parts: [...extraParts, { text: prompt }] }],
        generationConfig: {
          temperature,
          maxOutputTokens: maxTokens,
          ...(body.jsonOutput ? { responseMimeType: "application/json" } : {}),
        },
      }),
    },
  );

  if (!res.ok) {
    const detail = (await res.text()).slice(0, 300);
    console.error(`Gemini ${res.status} (${model}) user=${user.id}: ${detail}`);
    return json(502, { error: `Gemini HTTP ${res.status}`, detail });
  }

  const out = await res.json();
  const parts = out?.candidates?.[0]?.content?.parts ?? [];
  const text = parts.map((p: { text?: string }) => p.text ?? "").join("").trim();
  return json(200, { text });
});