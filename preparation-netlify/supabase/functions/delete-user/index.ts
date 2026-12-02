// V19 uniquement — suppression définitive d'un participant.
// À déployer comme Edge Function Supabase après application et tests de la migration SQL.
// La RPC admin_delete_user_data effectue les contrôles admin, anti-auto-suppression,
// anti-suppression d'un administrateur, annulations, promotions et suppression allowed_users.
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const env = (name: string) => Deno.env.get(name) || "";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const url = env("SUPABASE_URL");
  const anonKey = env("SUPABASE_ANON_KEY");
  const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceKey) return json({ error: "missing_server_configuration" }, 503);

  const authHeader = req.headers.get("Authorization") || "";
  const token = authHeader.replace(/^Bearer\s+/i, "").trim();
  if (!token) return json({ error: "missing_bearer_token" }, 401);

  let body: { user_id?: unknown };
  try {
    body = await req.json();
  } catch {
    return json({ error: "invalid_json" }, 400);
  }
  const userId = typeof body.user_id === "string" ? body.user_id.trim() : "";
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(userId)) {
    return json({ error: "invalid_user_id" }, 400);
  }

  // Client avec le JWT de l'administrateur : auth.uid() reste celui de l'appelant
  // et la RPC applique les contrôles de droits en base.
  const callerClient = createClient(url, anonKey, {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: callerData, error: callerError } = await callerClient.auth.getUser(token);
  if (callerError || !callerData.user) return json({ error: "invalid_session" }, 401);

  const { data: authUserId, error: rpcError } = await callerClient.rpc("admin_delete_user_data", {
    p_user_id: userId,
  });
  if (rpcError) {
    const message = rpcError.message || "database_delete_failed";
    const status = /administrateur|autorisé|soi-même|administrateur actif/i.test(message) ? 403 : 400;
    return json({ error: message }, status);
  }

  // La partie SQL est déjà terminée et atomique. Si Auth échoue, l'accès applicatif
  // est néanmoins retiré ; retourner un statut distinct pour permettre une reprise.
  if (typeof authUserId !== "string" || !authUserId) {
    return json({
      success: false,
      database_deleted: true,
      auth_deleted: false,
      error: "auth_user_id_missing",
    }, 502);
  }

  const adminClient = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { error: authDeleteError } = await adminClient.auth.admin.deleteUser(authUserId);
  if (authDeleteError) {
    return json({
      success: false,
      database_deleted: true,
      auth_deleted: false,
      error: "database_deleted_auth_delete_failed",
      details: authDeleteError.message,
    }, 502);
  }

  return json({ success: true, database_deleted: true, auth_deleted: true });
});
