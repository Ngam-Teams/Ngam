import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.6";

/**
 * NGAM ACCOUNT DELETION EDGE FUNCTION (`delete-account`)
 * ---------------------------------------------------------------------------
 * Compliant with Malaysia PDPA 2010, Google Play Store, and Apple App Store
 * account deletion requirements for BOTH `Ngam` (Customer) and `Ngam Business`.
 *
 * Security & Fintech Guarantees:
 *  1. Strictly authenticates caller via Bearer JWT (`auth.getUser(token)`).
 *  2. Invokes `prepare_user_account_deletion(user.id)` to block deletion if
 *     there are unsettled merchant balances/payouts or active bookings/orders.
 *  3. Scrubs personal PII & anonymizes historical orders/bookings.
 *  4. Permanently removes `auth.users` via `auth.admin.deleteUser(user.id)`,
 *     or (when statutory financial ledger history exists) permanently revokes
 *     and bans the credential after erasing all PII.
 */

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return jsonResponse({ ok: false, code: "method_not_allowed", error: "Method not allowed" }, 405);
  }

  if (!supabaseUrl || !supabaseServiceKey) {
    return jsonResponse(
      { ok: false, code: "server_misconfigured", error: "Supabase service credentials missing" },
      500
    );
  }

  const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    // 1. Authenticate the caller using their Supabase JWT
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

    // 2. Run Fintech & PDPA pre-flight checks + PII scrub in PostgreSQL
    const { data: prepData, error: prepErr } = await supabaseAdmin.rpc(
      "prepare_user_account_deletion",
      { p_user_id: userId }
    );

    if (prepErr) {
      console.error("[delete-account] prepare_user_account_deletion RPC error:", prepErr);
      return jsonResponse(
        { ok: false, code: "rpc_failed", error: prepErr.message },
        500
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

    // 3. Permanently remove or permanently lock out auth.users credential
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
        deleteErr.message
      );
    }

    // Fallback or statutory financial retention mode:
    // Replace email/password, clear metadata, permanently ban login, and revoke sessions.
    const tombstoneEmail = `deleted-${userId}@deleted.ngam.invalid`;
    const randomPassword = `${crypto.randomUUID()}-${crypto.randomUUID()}-Aa1!`;

    const { error: updateErr } = await supabaseAdmin.auth.admin.updateUserById(userId, {
      email: tombstoneEmail,
      email_confirm: true,
      password: randomPassword,
      ban_duration: "876000h", // 100 years permanent lockout
      user_metadata: {
        deleted: true,
        deleted_at: new Date().toISOString(),
      },
    });

    if (updateErr) {
      console.error("[delete-account] permanent lockout failed:", updateErr);
      return jsonResponse(
        { ok: false, code: "delete_failed", error: updateErr.message },
        500
      );
    }

    // Best-effort revoke active refresh tokens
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
    const msg = err instanceof Error ? err.message : String(err);
    return jsonResponse({ ok: false, code: "internal_error", error: msg }, 500);
  }
});
