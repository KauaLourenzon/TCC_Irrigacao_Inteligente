import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function response(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function sha256(value: string) {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function randomToken() {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return Array.from(bytes)
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") return response({ error: "somente POST" }, 405);

  try {
    const authorization = request.headers.get("authorization") ?? "";
    const accessToken = authorization.replace(/^Bearer\s+/i, "").trim();
    if (!accessToken) return response({ error: "sessao ausente" }, 401);

    const { data: authData, error: authError } = await admin.auth.getUser(accessToken);
    if (authError || !authData.user) return response({ error: "sessao invalida" }, 401);

    const body = await request.json() as Record<string, unknown>;
    const deviceId = String(body.device_id ?? "").trim();
    const plantId = String(body.plant_id ?? "").trim();
    if (!deviceId || !plantId) {
      return response({ error: "device_id e plant_id sao obrigatorios" }, 400);
    }

    const { data: plant, error: plantError } = await admin
      .from("plants")
      .select("id")
      .eq("id", plantId)
      .eq("user_id", authData.user.id)
      .is("deleted_at", null)
      .maybeSingle();
    if (plantError) throw plantError;
    if (!plant) return response({ error: "planta nao pertence ao usuario" }, 403);

    const deviceToken = randomToken();
    const tokenHash = await sha256(deviceToken);
    const { error: deviceError } = await admin
      .from("esp32_devices")
      .upsert({
        user_id: authData.user.id,
        plant_id: plantId,
        device_id: deviceId,
        token_hash: tokenHash,
        name: String(body.name ?? "ESP32 de irrigacao"),
        active: true,
        last_seen_at: new Date().toISOString(),
      }, { onConflict: "device_id" });
    if (deviceError) throw deviceError;

    // O token em texto puro só é devolvido nesta resposta para ser gravado
    // imediatamente no ESP32. Ele não é salvo no banco nem no aplicativo.
    return response({ ok: true, device_id: deviceId, device_token: deviceToken });
  } catch (error) {
    console.error(error);
    return response({ error: "falha ao provisionar dispositivo" }, 500);
  }
});
