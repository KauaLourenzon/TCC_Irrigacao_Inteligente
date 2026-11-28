import { createClient } from "npm:@supabase/supabase-js@2";

const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(supabaseUrl, serviceRoleKey, {
  auth: {
    autoRefreshToken: false,
    persistSession: false,
    detectSessionInUrl: false,
  },
});

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-device-token, x-idempotency-key, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function jsonResponse(body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function sha256(value: string) {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function finiteNumber(value: unknown, min?: number, max?: number) {
  if (typeof value !== "number" || !Number.isFinite(value)) return null;
  if (min !== undefined && value < min) return null;
  if (max !== undefined && value > max) return null;
  return value;
}

function timestampFrom(value: unknown) {
  const seconds = typeof value === "number" ? value : Number(value);
  if (!Number.isFinite(seconds) || seconds < 100000) {
    return new Date().toISOString();
  }
  const milliseconds = seconds > 100000000000 ? seconds : seconds * 1000;
  const date = new Date(milliseconds);
  return Number.isNaN(date.getTime()) ? new Date().toISOString() : date.toISOString();
}

function deviceTokenFrom(request: Request) {
  const authorization = request.headers.get("authorization") ?? "";
  if (authorization.toLowerCase().startsWith("bearer ")) {
    return authorization.slice(7).trim();
  }
  return request.headers.get("x-device-token")?.trim() ?? "";
}

function eventMode(eventName: string) {
  if (eventName.startsWith("manual_")) return "manual";
  if (eventName.startsWith("programado_")) return "programado";
  if (eventName.startsWith("inteligente_")) return "inteligente";
  return "inteligente";
}

type NotificationDecision = {
  critical: boolean;
  preference?: string;
  title: string;
  body: string;
};

function eventNotification(eventName: string): NotificationDecision | null {
  if (
    eventName === "reservatorio_sem_agua" ||
    eventName === "irrigacao_bloqueada_sem_agua" ||
    eventName === "irrigacao_cancelada_reservatorio_vazio"
  ) {
    return {
      critical: true,
      title: "Reservatório vazio ou com pouca água",
      body: "A irrigação foi bloqueada/cancelada. Reabasteça o reservatório.",
    };
  }
  if (
    eventName === "irrigacao_cancelada_parada_emergencia" ||
    eventName.includes("emergency")
  ) {
    return {
      critical: true,
      title: "Corte de emergência acionado",
      body: "A bomba e as válvulas foram desligadas por segurança.",
    };
  }
  if (eventName === "anomalia_sensor_bme280" || eventName === "anomalia_sensor_veml7700") {
    const sensor = eventName.includes("bme280") ? "BME280" : "VEML7700";
    return {
      critical: true,
      title: "Anomalia em sensor",
      body: `O sensor ${sensor} não está respondendo corretamente.`,
    };
  }
  if (eventName === "alerta_estresse_termico") {
    return {
      critical: false,
      preference: "thermal_stress",
      title: "Estresse térmico",
      body: "A temperatura está acima do limite configurado.",
    };
  }
  if (eventName === "alerta_luminosidade_excedente") {
    return {
      critical: false,
      preference: "excessive_light",
      title: "Luminosidade excedente",
      body: "A luminosidade está acima do limite configurado.",
    };
  }
  if (eventName === "alerta_luminosidade_insuficiente") {
    return {
      critical: false,
      preference: "insufficient_light",
      title: "Luminosidade insuficiente",
      body: "A luminosidade está abaixo do valor ideal da planta.",
    };
  }
  if (eventName === "alerta_solo_seco") {
    return {
      critical: false,
      preference: "dry_soil",
      title: "Solo seco — hora de regar",
      body: "A umidade do solo está abaixo do limite configurado.",
    };
  }
  if (eventName === "alerta_umidade_ar_baixa") {
    return {
      critical: false,
      preference: "dry_air",
      title: "Sugestão de nebulização",
      body: "A umidade do ar está abaixo do limite configurado.",
    };
  }
  if (eventName.includes("irrigacao_finalizada_por_seguranca")) {
    return {
      critical: false,
      preference: "safety_watchdog",
      title: "Trava de segurança acionada",
      body: "A irrigação foi encerrada pelo tempo máximo de segurança.",
    };
  }
  if (eventName.includes("irrigacao_finalizada_")) {
    const manual = eventName.startsWith("manual_");
    return {
      critical: false,
      preference: manual ? "manual_completed" : "irrigation_completed",
      title: manual ? "Irrigação manual finalizada" : "Irrigação realizada",
      body: manual
        ? "A irrigação manual foi encerrada."
        : eventName.includes("umidade")
        ? "Modo: umidade do solo; a umidade-alvo foi atingida."
        : "Modo: duração; o tempo configurado foi atingido.",
    };
  }
  return null;
}

function isDaytimeEvent(payload: Record<string, unknown>) {
  const localHour = finiteNumber(payload.hora_local, 0, 23);
  // O firmware envia a hora local. Sem ela, mantém-se a proteção do horário
  // usando o relógio do servidor em UTC-3.
  const hour = localHour === null
    ? (new Date().getUTCHours() + 21) % 24
    : localHour;
  return hour >= 5 && hour < 17;
}

function base64Url(bytes: Uint8Array) {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlText(value: string) {
  return base64Url(new TextEncoder().encode(value));
}

function pemToBytes(pem: string) {
  const base64 = pem.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const binary = atob(base64);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}

async function firebaseAccessToken(serviceAccount: Record<string, string>) {
  const issuedAt = Math.floor(Date.now() / 1000);
  const header = base64UrlText(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = base64UrlText(JSON.stringify({
    iss: serviceAccount.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: issuedAt,
    exp: issuedAt + 3600,
  }));
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(serviceAccount.private_key).buffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  );
  const assertion = `${unsigned}.${base64Url(new Uint8Array(signature))}`;
  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  if (!tokenResponse.ok) throw new Error(`Firebase OAuth HTTP ${tokenResponse.status}`);
  const tokenBody = await tokenResponse.json() as { access_token?: string };
  if (!tokenBody.access_token) throw new Error("Firebase OAuth sem access_token");
  return tokenBody.access_token;
}

async function sendFirebaseNotification(
  decision: NotificationDecision,
  eventName: string,
  plantId: string,
  userId: string,
  payload: Record<string, unknown>,
): Promise<{ devices: number; sent: number; failed: number }> {
  const rawServiceAccount = Deno.env.get("FIREBASE_SERVICE_ACCOUNT_JSON");
  if (!rawServiceAccount) {
    console.error("FIREBASE_SERVICE_ACCOUNT_JSON nao configurado");
    return { devices: 0, sent: 0, failed: 1 };
  }
  const serviceAccount = JSON.parse(rawServiceAccount) as Record<string, string>;
  const accessToken = await firebaseAccessToken(serviceAccount);
  const { data: devices, error } = await admin
    .from("notification_devices")
    .select("id, fcm_token")
    .eq("user_id", userId)
    .eq("active", true);
  if (error) throw error;
  const endpoint = `https://fcm.googleapis.com/v1/projects/${serviceAccount.project_id}/messages:send`;

  let sent = 0;
  let failed = 0;
  await Promise.all((devices ?? []).map(async (device) => {
    const fcmToken = String(device.fcm_token ?? "");
    if (!fcmToken) return;
    const result = await fetch(endpoint, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: {
          token: fcmToken,
          notification: { title: decision.title, body: decision.body },
          data: {
            event_name: eventName,
            plant_id: plantId,
            critical: decision.critical ? "true" : "false",
            payload: JSON.stringify(payload),
          },
          android: { priority: decision.critical ? "high" : "normal" },
        },
      }),
    });
    if (result.ok) {
      sent++;
      return;
    }
    failed++;
    const errorText = await result.text();
    console.error(`FCM falhou para ${device.id}: ${result.status} ${errorText}`);
    if (result.status === 404 || errorText.includes("UNREGISTERED")) {
      await admin.from("notification_devices").update({ active: false }).eq("id", device.id);
    }
  }));
  console.log(`FCM: devices=${devices?.length ?? 0} sent=${sent} failed=${failed}`);
  return { devices: devices?.length ?? 0, sent, failed };
}

function irrigationEventFrom(
  body: Record<string, unknown>,
  eventName: string,
  deviceId: string,
  plantId: string,
) {
  const isFinished = eventName.includes("irrigacao_finalizada_");
  const isCancelled = eventName.includes("irrigacao_cancelada_");
  const isBlocked = eventName.includes("irrigacao_bloqueada_");
  if (!isFinished && !isCancelled && !isBlocked) return null;

  const valve = finiteNumber(body.valvula, 1, 2);
  if (valve === null) return null;
  const status = isFinished ? "completed" : "interrupted";
  const startedAt = timestampFrom(body.inicio);
  const occurredAt = timestampFrom(body.timestamp);
  const duration = finiteNumber(body.duracao_segundos, 0);

  return {
    client_id: String(body.client_id),
    plant_id: plantId,
    device_id: deviceId,
    valve: `valve_${valve}`,
    mode: eventMode(eventName),
    started_at: startedAt,
    finished_at: occurredAt,
    duration_seconds: duration === null ? null : Math.round(duration),
    status,
    cancellation_reason: isFinished ? null : eventName,
  };
}

async function ingestTelemetry(
  body: Record<string, unknown>,
  deviceId: string,
  plantId: string,
) {
  const sensors = (body.sensores ?? {}) as Record<string, unknown>;
  const bmeOk = sensors.bme280_ok !== false;
  const vemlOk = sensors.veml7700_ok !== false;
  const row = {
    client_id: String(body.client_id),
    plant_id: plantId,
    device_id: deviceId,
    soil_moisture: finiteNumber(sensors.umidade_solo, 0, 100),
    temperature: bmeOk ? finiteNumber(sensors.temperatura) : null,
    air_humidity: bmeOk ? finiteNumber(sensors.umidade_ar, 0, 100) : null,
    illuminance: vemlOk ? finiteNumber(sensors.luminosidade, 0) : null,
    recorded_at: timestampFrom(body.timestamp),
  };
  const { error } = await admin
    .from("sensor_readings")
    .upsert(row, { onConflict: "client_id", ignoreDuplicates: true });
  if (error) throw error;
  return jsonResponse({ ok: true, type: "telemetry", client_id: body.client_id });
}

async function ingestEvent(
  body: Record<string, unknown>,
  deviceId: string,
  plantId: string,
  userId: string,
) {
  const eventName = String(body.evento ?? "");
  if (!eventName) return jsonResponse({ error: "evento obrigatorio" }, 400);

  const rawEvent = {
    client_id: String(body.client_id),
    device_id: deviceId,
    plant_id: plantId,
    event_name: eventName,
    event_id: finiteNumber(body.evento_id, 0),
    occurred_at: timestampFrom(body.timestamp),
    payload: body,
  };
  const { data: existingEvent, error: existingError } = await admin
    .from("device_events")
    .select("id")
    .eq("client_id", rawEvent.client_id)
    .maybeSingle();
  if (existingError) throw existingError;
  let isNewEvent = !existingEvent;
  if (isNewEvent) {
    const { error: rawError } = await admin
      .from("device_events")
      .insert(rawEvent);
    if (rawError) {
      if (!String(rawError.message).toLowerCase().includes("duplicate")) throw rawError;
      isNewEvent = false;
    }
  }

  const irrigationEvent = irrigationEventFrom(body, eventName, deviceId, plantId);
  if (irrigationEvent) {
    const { error: irrigationError } = await admin
      .from("irrigation_events")
      .upsert(irrigationEvent, { onConflict: "client_id", ignoreDuplicates: true });
    if (irrigationError) throw irrigationError;
  }
  const decision = eventNotification(eventName);
  const isLightEvent = decision?.preference === "excessive_light" ||
    decision?.preference === "insufficient_light";
  let notificationSummary = { devices: 0, sent: 0, failed: 0 };
  if (isNewEvent && decision && (decision.critical || decision.preference) &&
      (!isLightEvent || isDaytimeEvent(body))) {
    let shouldSend = decision.critical;
    if (!shouldSend && decision.preference) {
      const { data: preferences, error: preferencesError } = await admin
        .from("plant_notification_preferences")
        .select(decision.preference)
        .eq("plant_id", plantId)
        .maybeSingle();
      if (preferencesError) throw preferencesError;
      const preferenceValue = preferences && typeof preferences === "object"
        ? (preferences as Record<string, unknown>)[decision.preference]
        : null;
      shouldSend = preferenceValue === true;
    }
    if (shouldSend) {
      try {
        notificationSummary = await sendFirebaseNotification(
          decision,
          eventName,
          plantId,
          userId,
          body,
        );
      } catch (notificationError) {
        console.error(notificationError);
        notificationSummary.failed = 1;
      }
    }
  }
  return jsonResponse({
    ok: true,
    type: "event",
    client_id: body.client_id,
    notification_devices: notificationSummary.devices,
    notifications_sent: notificationSummary.sent,
    notifications_failed: notificationSummary.failed,
  });
}

async function replayQueue(request: Request) {
  const authorization = request.headers.get("authorization") ?? "";
  const accessToken = authorization.replace(/^Bearer\s+/i, "").trim();
  if (!accessToken) return jsonResponse({ error: "sessao ausente" }, 401);

  const { data: authData, error: authError } = await admin.auth.getUser(accessToken);
  if (authError || !authData.user) return jsonResponse({ error: "sessao invalida" }, 401);
  const body = await request.json() as Record<string, unknown>;
  const plantId = String(body.plant_id ?? "");
  const items = Array.isArray(body.items) ? body.items : [];
  if (!plantId || items.length > 50) {
    return jsonResponse({ error: "plant_id obrigatorio e limite de 50 itens" }, 400);
  }

  const { data: plant, error: plantError } = await admin
    .from("plants")
    .select("id")
    .eq("id", plantId)
    .eq("user_id", authData.user.id)
    .is("deleted_at", null)
    .maybeSingle();
  if (plantError) throw plantError;
  if (!plant) return jsonResponse({ error: "planta nao pertence ao usuario" }, 403);

  let processed = 0;
  for (const item of items) {
    if (!item || typeof item !== "object") continue;
    const itemMap = item as Record<string, unknown>;
    const type = String(itemMap.type ?? "");
    const rawBody = String(itemMap.body ?? "");
    if (type !== "evento" && type !== "telemetria" || !rawBody) {
      return jsonResponse({ error: "item de fila invalido" }, 400);
    }
    const queuedBody = JSON.parse(rawBody) as Record<string, unknown>;
    if (String(queuedBody.plant_id ?? "") !== plantId) {
      return jsonResponse({ error: "plant_id do item invalido" }, 403);
    }
    const deviceId = String(queuedBody.device_id ?? "");
    if (!deviceId) return jsonResponse({ error: "device_id ausente" }, 400);
    const { data: device, error: deviceError } = await admin
      .from("esp32_devices")
      .select("device_id")
      .eq("device_id", deviceId)
      .eq("plant_id", plantId)
      .eq("user_id", authData.user.id)
      .maybeSingle();
    if (deviceError) throw deviceError;
    if (!device) return jsonResponse({ error: "dispositivo nao pertence a planta" }, 403);

    if (type === "evento") {
      await ingestEvent(queuedBody, deviceId, plantId, authData.user.id);
    } else {
      await ingestTelemetry(queuedBody, deviceId, plantId);
    }
    processed++;
  }
  return jsonResponse({ ok: true, processed });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse({ error: "somente POST e aceito" }, 405);
  }

  try {
    const path = new URL(request.url).pathname;
    if (path.endsWith("/replay")) return await replayQueue(request);

    const token = deviceTokenFrom(request);
    if (!token) return jsonResponse({ error: "token do dispositivo ausente" }, 401);

    const tokenHash = await sha256(token);
    const { data: device, error: deviceError } = await admin
      .from("esp32_devices")
      .select("device_id, plant_id, user_id, active")
      .eq("token_hash", tokenHash)
      .eq("active", true)
      .maybeSingle();
    if (deviceError) throw deviceError;
    if (!device) return jsonResponse({ error: "dispositivo nao autorizado" }, 401);
    if (!device.plant_id) return jsonResponse({ error: "dispositivo sem planta" }, 409);

    const body = await request.json() as Record<string, unknown>;
    const bodyDeviceId = String(body.device_id ?? "");
    const clientId = String(body.client_id ?? "");
    if (!bodyDeviceId || bodyDeviceId !== device.device_id) {
      return jsonResponse({ error: "device_id invalido" }, 403);
    }
    if (!clientId) return jsonResponse({ error: "client_id obrigatorio" }, 400);

    await admin
      .from("esp32_devices")
      .update({ last_seen_at: new Date().toISOString() })
      .eq("device_id", device.device_id);

    if (path.endsWith("/events")) {
      return await ingestEvent(body, device.device_id, device.plant_id, device.user_id);
    }
    return await ingestTelemetry(body, device.device_id, device.plant_id);
  } catch (error) {
    console.error(error);
    return jsonResponse({ error: "falha ao processar dados do ESP32" }, 500);
  }
});
