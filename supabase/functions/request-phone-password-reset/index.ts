import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.6";

/**
 * NGAM PHONE PASSWORD RESET EDGE FUNCTION (`request-phone-password-reset`)
 * ---------------------------------------------------------------------------
 * Replaces direct client calls to `lookup_account_by_phone` RPC so raw emails
 * and user names are NEVER returned to anonymous callers (PDPA compliant).
 *
 * Flow:
 *  1. Normalizes & validates Malaysian phone number.
 *  2. Looks up exact phone match server-side via `service_role`.
 *  3. Triggers Supabase Auth `resetPasswordForEmail` directly from the server
 *     with a strictly whitelisted `redirectTo` URL.
 *  4. Returns ONLY `{ success: true, masked_email }` (zero raw email/name leak).
 */

const PROD_ORIGINS = new Set([
  "https://ngam.dev",
  "https://www.ngam.dev",
  "https://business.ngam.dev",
  "https://admin.ngam.dev",
  "https://teams.ngam.dev",
]);

const STAGING_ORIGINS = new Set([
  "https://staging.ngam.dev",
  "https://staging-business.ngam.dev",
  "https://staging-admin.ngam.dev",
  "https://staging-teams.ngam.dev",
]);

const STAGING_PAGES_REGEX =
  /^https:\/\/[a-z0-9-]+\.(ngam|ngam-business|ngam-admin|ngam-teams)\.pages\.dev$/i;

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") || "";

const IS_STAGING_PROJECT = supabaseUrl.includes("wnqlojritbuvpyntwfhb");
const DEFAULT_CUSTOMER_ORIGIN = IS_STAGING_PROJECT
  ? "https://staging.ngam.dev"
  : "https://ngam.dev";

function isProdOrigin(origin: string): boolean {
  return PROD_ORIGINS.has(origin);
}

function isStagingOrigin(origin: string): boolean {
  return STAGING_ORIGINS.has(origin) || STAGING_PAGES_REGEX.test(origin);
}

function isAllowedOrigin(origin: string): boolean {
  if (!origin) return false;
  return isProdOrigin(origin) || isStagingOrigin(origin);
}

/** Strict same-environment redirect validator (blocks cross-env Staging <-> Production redirects). */
function isAllowedRedirectOriginForProject(origin: string): boolean {
  if (!origin) return false;
  return IS_STAGING_PROJECT ? isStagingOrigin(origin) : isProdOrigin(origin);
}

function buildCorsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") ?? "";
  const allowOrigin = isAllowedOrigin(origin) ? origin : DEFAULT_CUSTOMER_ORIGIN;
  return {
    "Access-Control-Allow-Origin": allowOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

function sanitizeRedirectUrl(raw: unknown, reqOrigin: string): string {
  const safeOrigin = isAllowedRedirectOriginForProject(reqOrigin)
    ? reqOrigin
    : DEFAULT_CUSTOMER_ORIGIN;
  const fallback = `${safeOrigin}/reset-password`;
  if (typeof raw !== "string" || !raw.trim()) return fallback;
  const trimmed = raw.trim();
  if (
    trimmed === "io.supabase.ngambusiness://login-callback" ||
    trimmed === "io.supabase.ngam://reset-password"
  ) {
    return trimmed;
  }
  try {
    const u = new URL(trimmed);
    if (u.protocol === "https:" && isAllowedRedirectOriginForProject(u.origin)) {
      return u.toString();
    }
  } catch {
    // fall through
  }
  return fallback;
}

serve(async (req: Request) => {
  const corsHeaders = buildCorsHeaders(req);

  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ success: false, message: "Method not allowed" }), {
      status: 405,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  try {
    if (!supabaseUrl || !supabaseServiceKey) {
      return new Response(
        JSON.stringify({ success: false, message: "Service configuration unavailable" }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const body = await req.json();
    const rawPhone = String(body?.phone ?? "").trim();
    const reqOrigin = (req.headers.get("origin") ?? "").trim();
    const redirectTo = sanitizeRedirectUrl(body?.redirect_to ?? body?.redirectTo, reqOrigin);

    if (!rawPhone) {
      return new Response(
        JSON.stringify({ success: false, message: "Sila masukkan nombor telefon yang sah." }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const { data: lookupData, error: lookupErr } = await supabaseAdmin.rpc(
      "lookup_account_by_phone",
      { phone_input: rawPhone },
    );

    if (lookupErr) {
      console.error("[request-phone-password-reset] Lookup error:", lookupErr);
      return new Response(
        JSON.stringify({ success: false, message: "Ralat pelayan semasa menyemak akaun." }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    const result = (lookupData && typeof lookupData === "object")
      ? (lookupData as Record<string, unknown>)
      : {};

    const foundEmail = String(result.email || "").trim();
    const maskedEmail = String(result.masked_email || "").trim();

    if (result.success !== true || !foundEmail) {
      return new Response(
        JSON.stringify({
          success: false,
          message: String(
            result.message || "Tiada akaun dijumpai untuk nombor telefon tersebut.",
          ),
        }),
        { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } },
      );
    }

    // Trigger password recovery email server-side via Supabase GoTrue
    const recoveryClient = createClient(
      supabaseUrl,
      supabaseAnonKey || supabaseServiceKey,
      { auth: { autoRefreshToken: false, persistSession: false } },
    );

    const { error: resetErr } = await recoveryClient.auth.resetPasswordForEmail(
      foundEmail,
      { redirectTo },
    );

    if (resetErr) {
      console.error("[request-phone-password-reset] resetPasswordForEmail failed:", resetErr.message);
      const isRateLimited = /rate|limit|too many|429/i.test(resetErr.message || "");
      return new Response(
        JSON.stringify({
          success: false,
          message: isRateLimited
            ? "Terlalu banyak permintaan. Sila cuba lagi sebentar nanti."
            : "Gagal menghantar pautan tetapan semula kata laluan.",
        }),
        {
          status: isRateLimited ? 429 : 500,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    // Strictly return ONLY masked_email (never expose raw email or full name)
    return new Response(
      JSON.stringify({
        success: true,
        masked_email: maskedEmail,
      }),
      { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  } catch (err) {
    console.error("[request-phone-password-reset] Unexpected error:", err);
    return new Response(
      JSON.stringify({ success: false, message: "Ralat pelayan dalaman." }),
      { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } },
    );
  }
});
