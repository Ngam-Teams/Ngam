import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.6";

/**
 * NGAM ACCOUNT DELETION EDGE FUNCTION (`delete-account`)
 * ---------------------------------------------------------------------------
 * Compliant with Malaysia PDPA 2010, Google Play Store, and Apple App Store
 * account deletion requirements for BOTH `Ngam` (Customer) and `Ngam Business`.
 */

const ALLOWED_ORIGINS = new Set([
  "https://ngam.dev",
  "https://www.ngam.dev",
  "https://business.ngam.dev",
  "https://admin.ngam.dev",
  "https://teams.ngam.dev",
  "https://staging.ngam.dev",
  "https://staging-business.ngam.dev",
  "https://staging-admin.ngam.dev",
  "https://staging-teams.ngam.dev",
]);

function isAllowedOrigin(origin: string): boolean {
  if (!origin) return false;
  if (ALLOWED_ORIGINS.has(origin)) return true;
  return /^https:\/\/([a-z0-9-]+\.)?(ngam\.dev|ngam\.pages\.dev|ngam-business\.pages\.dev|ngam-admin\.pages\.dev|ngam-teams\.pages\.dev)$/i.test(
    origin,
  );
}

function buildCorsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") ?? "";
  const allowOrigin = isAllowedOrigin(origin) ? origin : "https://ngam.dev";
  return {
    "Access-Control-Allow-Origin": allowOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";

serve(async (req: Request) => {
  const corsHeaders = buildCorsHeaders(req);
  const jsonResponse = (body: Record<string, unknown>, status = 200): Response =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ ok: false, code: "method_not_allowed", error: "Method not allowed" }, 405);
  }

  if (!supabaseUrl || !supabaseServiceKey) {
    return jsonResponse(
      { ok: false, code: "server_misconfigured", error: "Service unavailable" },
      500,
    );
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const authHeader = req.headers.get("Authorization") || "";
    if (!/^Bearer\s+/i.test(authHeader)) {
      return jsonResponse({ ok: false, code: "unauthorized", error: "Missing authorization token" }, 401);
    }
    const jwt = authHeader.replace(/^Bearer\s+/i, "").trim();
    const { data: userData, error: userErr } = await supabaseAdmin.auth.getUser(jwt);
    if (userErr || !userData?.user) {
      return jsonResponse({ ok: false, code: "unauthorized", error: "Invalid or expired session" }, 401);
    }

    const userId = userData.user.id;

    const { data: prepData, error: prepErr } = await supabaseAdmin.rpc(
      "prepare_user_account_deletion",
      { p_user_id: userId },
    );

    if (prepErr) {
      console.error("[delete-account] prepare_user_account_deletion RPC error:", prepErr);
      return jsonResponse(
        { ok: false, code: "rpc_failed", error: "Gagal memproses pemadaman akaun buat masa ini." },
        500,
      );
    }

    const prep = (prepData && typeof prepData === "object")
      ? (prepData as Record<string, unknown>)
      : { ok: false, code: "unknown_error", message: "Unexpected RPC response" };

    if (prep.ok !== true) {
      const code = String(prep.code || "blocked");
      const message = String(prep.message || "Akaun tidak dapat dipadamkan buat masa ini.");
      return jsonResponse({ ok: false, code, error: message }, 409);
    }

    const mode = String(prep.mode || "hard_delete");

    if (mode === "hard_delete") {
      const { error: deleteErr } = await supabaseAdmin.auth.admin.deleteUser(userId);
      if (!deleteErr) {
        return jsonResponse({
          ok: true,
          mode: "hard_delete",
          message: "Akaun anda telah dipadamkan secara kekal.",
        });
      }
      console.warn(
        "[delete-account] hard deleteUser blocked by FK, falling back to permanent PII scrub & ban:",
        deleteErr.message,
      );
    }

    const tombstoneEmail = `deleted-${userId}@deleted.ngam.invalid`;
    const randomPassword = `${crypto.randomUUID()}-${crypto.randomUUID()}-Aa1!`;

    const { error: updateErr } = await supabaseAdmin.auth.admin.updateUserById(userId, {
      email: tombstoneEmail,
      email_confirm: true,
      password: randomPassword,
      ban_duration: "876000h",
      user_metadata: {
        deleted: true,
        deleted_at: new Date().toISOString(),
      },
    });

    if (updateErr) {
      console.error("[delete-account] permanent lockout failed:", updateErr);
      return jsonResponse(
        { ok: false, code: "delete_failed", error: "Gagal menyahaktifkan akaun." },
        500,
      );
    }

    try {
      await supabaseAdmin.auth.admin.signOut(jwt, "global");
    } catch (_) {
      // Ignore if session already invalidated
    }

    return jsonResponse({
      ok: true,
      mode: "anonymize_and_ban",
      message: "Akaun anda telah dinyahaktifkan secara kekal dan data peribadi anda telah dipadamkan.",
    });
  } catch (err) {
    console.error("[delete-account] unexpected error:", err);
    return jsonResponse({ ok: false, code: "internal_error", error: "Internal server error" }, 500);
  }
});
