import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.6";

/**
 * NGAM PAYMENT WEBHOOK & CHIP ASIA PROXY EDGE FUNCTION (`payment-webhook`)
 * ---------------------------------------------------------------------------
 * Fungsi 3-dalam-1 untuk Ekosistem Ngam & Ngam Business:
 *  1. `action: 'create_purchase'` — Cipta transaksi CHIP Collect (mengelakkan ralat CORS di Web & menyembunyikan CHIP_API_KEY di pelayan).
 *  2. `action: 'check_status'`    — Semak status transaksi CHIP secara langsung dari pelayan CHIP (`/purchases/{id}/`).
 *  3. Webhook Callback CHIP/Bank  — Menerima POST callback automatik daripada CHIP (`event_type: 'purchase.paid'` dll.) dan mengemas kini `orders` atau `bookings` di Supabase.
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

const IS_STAGING_PROJECT = (Deno.env.get("SUPABASE_URL") || "").includes(
  "wnqlojritbuvpyntwfhb",
);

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

/** Strict same-environment redirect check (blocks cross-env Production <-> Staging redirects). */
function isAllowedRedirectOriginForProject(origin: string): boolean {
  if (!origin) return false;
  return IS_STAGING_PROJECT ? isStagingOrigin(origin) : isProdOrigin(origin);
}

function resolveDefaultCustomerOrigin(req: Request): string {
  const origin = (req.headers.get("origin") ?? "").trim();
  if (
    IS_STAGING_PROJECT &&
    (origin === "https://staging.ngam.dev" ||
      /^https:\/\/[a-z0-9-]+\.ngam\.pages\.dev$/i.test(origin))
  ) {
    return origin;
  }
  return DEFAULT_CUSTOMER_ORIGIN;
}

function buildCorsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get("origin") ?? "";
  const allowOrigin = isAllowedOrigin(origin) ? origin : DEFAULT_CUSTOMER_ORIGIN;
  return {
    "Access-Control-Allow-Origin": allowOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-signature, x-webhook-signature, x-chip-signature",
    "Access-Control-Allow-Methods": "POST, GET, OPTIONS",
    "Vary": "Origin",
  };
}

function sanitizeRedirectUrl(raw: unknown, fallback: string): string {
  if (typeof raw !== "string" || !raw.trim()) return fallback;
  try {
    const parsed = new URL(raw.trim());
    if (parsed.protocol === "https:" && isAllowedRedirectOriginForProject(parsed.origin)) {
      return parsed.toString();
    }
  } catch {
    // Fall back to official same-environment URL
  }
  return fallback;
}

function sanitizeChipResponseForClient(
  chipData: Record<string, unknown> | null | undefined,
  extra?: Record<string, unknown>,
): Record<string, unknown> {
  const purchase = (chipData?.purchase && typeof chipData.purchase === "object")
    ? (chipData.purchase as Record<string, unknown>)
    : undefined;
  const payment = (chipData?.payment && typeof chipData.payment === "object")
    ? (chipData.payment as Record<string, unknown>)
    : undefined;
  const tx = (chipData?.transaction_data && typeof chipData.transaction_data === "object")
    ? (chipData.transaction_data as Record<string, unknown>)
    : undefined;

  return {
    id: chipData?.id,
    status: chipData?.status,
    reference: chipData?.reference,
    checkout_url: chipData?.checkout_url,
    purchase: purchase
      ? {
          total: purchase.total,
          currency: purchase.currency,
        }
      : undefined,
    payment: payment
      ? {
          payment_type: payment.payment_type,
        }
      : undefined,
    transaction_data: tx
      ? {
          payment_method: tx.payment_method,
        }
      : undefined,
    ...(extra ?? {}),
  };
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const chipBrandId = Deno.env.get("CHIP_BRAND_ID") || "844a8f74-4426-4285-9a90-3c39e1259e75";
const chipApiKey = Deno.env.get("CHIP_API_KEY") || "";
const chipPublicKeyPem = Deno.env.get("CHIP_PUBLIC_KEY") || Deno.env.get("PAYMENT_WEBHOOK_SECRET") || "";

const supabase = createClient(supabaseUrl, supabaseServiceKey);
const CHIP_BASE_URL = "https://gate.chip-in.asia/api/v1";

async function authenticateCaller(
  req: Request,
): Promise<{ ok: true; userId: string; isSuperAdmin: boolean } | { ok: false; status: number; error: string }> {
  const authHeader = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+/i.test(authHeader)) {
    return { ok: false, status: 401, error: "Pengesahan log masuk diperlukan." };
  }
  const jwt = authHeader.replace(/^Bearer\s+/i, "").trim();
  const { data: userData, error: userErr } = await supabase.auth.getUser(jwt);
  if (userErr || !userData?.user) {
    return { ok: false, status: 401, error: "Sesi log masuk tidak sah atau telah tamat tempoh." };
  }
  const userId = userData.user.id;
  const { data: roleRow } = await supabase
    .from("user_roles")
    .select("role")
    .eq("user_id", userId)
    .eq("role", "super_admin")
    .maybeSingle();
  return { ok: true, userId, isSuperAdmin: roleRow?.role === "super_admin" };
}

async function isBusinessOwnerOrStaff(userId: string, businessId: string | null | undefined): Promise<boolean> {
  if (!businessId) return false;
  const { data: biz } = await supabase
    .from("businesses")
    .select("owner_user_id")
    .eq("id", businessId)
    .maybeSingle();
  if (biz && String(biz.owner_user_id) === userId) return true;

  const { data: staff } = await supabase
    .from("team_members")
    .select("id")
    .eq("business_id", businessId)
    .eq("user_id", userId)
    .neq("status", "inactive")
    .limit(1);
  return Boolean(staff && staff.length > 0);
}

async function verifyTargetOwnership(
  userId: string,
  isSuperAdmin: boolean,
  targetId: string,
  chipPurchaseId = "",
): Promise<{ allowed: boolean; found: boolean; canonicalId: string; targetType?: "order" | "booking" }> {
  const cleanTarget = String(targetId || "").trim();
  const cleanPurchase = String(chipPurchaseId || "").trim();

  // Resolve order first (by UUID or chip_purchase_id)
  let ordRow: Record<string, unknown> | null = null;
  if (cleanTarget && UUID_REGEX.test(cleanTarget)) {
    const { data } = await supabase
      .from("orders")
      .select("id, business_id, customer_id, owner_user_id")
      .eq("id", cleanTarget)
      .maybeSingle();
    if (data) ordRow = data as Record<string, unknown>;
  }
  if (!ordRow && cleanPurchase && /^[A-Za-z0-9_-]{8,80}$/.test(cleanPurchase)) {
    const { data } = await supabase
      .from("orders")
      .select("id, business_id, customer_id, owner_user_id")
      .eq("chip_purchase_id", cleanPurchase)
      .maybeSingle();
    if (data) ordRow = data as Record<string, unknown>;
  }

  if (ordRow) {
    const allowed =
      isSuperAdmin ||
      String(ordRow.customer_id || "") === userId ||
      String(ordRow.owner_user_id || "") === userId ||
      (await isBusinessOwnerOrStaff(userId, String(ordRow.business_id || "")));
    return { allowed, found: true, canonicalId: String(ordRow.id), targetType: "order" };
  }

  // Resolve booking (by UUID, NB/RZRV ref, or chip_purchase_id)
  let bkRow: Record<string, unknown> | null = null;
  if (cleanTarget && UUID_REGEX.test(cleanTarget)) {
    const { data } = await supabase
      .from("bookings")
      .select("id, business_id, customer_id, booking_metadata")
      .eq("id", cleanTarget)
      .maybeSingle();
    if (data) bkRow = data as Record<string, unknown>;
  } else if (cleanTarget && (NGAM_BOOKING_REF_REGEX.test(cleanTarget) || /^RZRV-[A-Za-z0-9_-]{4,40}$/.test(cleanTarget))) {
    const upperRef = cleanTarget.toUpperCase();
    const { data } = await supabase
      .from("bookings")
      .select("id, business_id, customer_id, booking_metadata")
      .or(`booking_metadata->>short_ref.eq.${upperRef},booking_metadata->>booking_id.eq.${upperRef}`)
      .maybeSingle();
    if (data) bkRow = data as Record<string, unknown>;
  }
  if (!bkRow && cleanPurchase && /^[A-Za-z0-9_-]{8,80}$/.test(cleanPurchase)) {
    const { data } = await supabase
      .from("bookings")
      .select("id, business_id, customer_id, booking_metadata")
      .filter("booking_metadata->>chip_purchase_id", "eq", cleanPurchase)
      .maybeSingle();
    if (data) bkRow = data as Record<string, unknown>;
  }

  if (bkRow) {
    const meta = (bkRow.booking_metadata && typeof bkRow.booking_metadata === "object")
      ? (bkRow.booking_metadata as Record<string, unknown>)
      : {};
    const allowed =
      isSuperAdmin ||
      String(bkRow.customer_id || "") === userId ||
      String(meta.customer_auth_id || "") === userId ||
      (await isBusinessOwnerOrStaff(userId, String(bkRow.business_id || "")));
    return { allowed, found: true, canonicalId: String(bkRow.id), targetType: "booking" };
  }

  return { allowed: isSuperAdmin, found: false, canonicalId: cleanTarget };
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const b64 = pem
    .replace(/-----BEGIN PUBLIC KEY-----/g, "")
    .replace(/-----END PUBLIC KEY-----/g, "")
    .replace(/\\n/g, "")
    .replace(/"/g, "")
    .replace(/\s+/g, "");
  const binary = atob(b64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes.buffer;
}

async function verifyChipSignature(
  rawBody: string,
  signatureBase64: string,
  publicKeyPem: string
): Promise<boolean> {
  if (!publicKeyPem || !signatureBase64) return false;
  try {
    const keyBuffer = pemToArrayBuffer(publicKeyPem);
    const cryptoKey = await crypto.subtle.importKey(
      "spki",
      keyBuffer,
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["verify"]
    );

    const sigBinary = atob(signatureBase64.trim());
    const sigBytes = new Uint8Array(sigBinary.length);
    for (let i = 0; i < sigBinary.length; i++) {
      sigBytes[i] = sigBinary.charCodeAt(i);
    }

    const dataBytes = new TextEncoder().encode(rawBody);
    return await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      cryptoKey,
      sigBytes,
      dataBytes
    );
  } catch (err) {
    console.error("[payment-webhook] RSA-SHA256 signature verification error:", err);
    return false;
  }
}

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NGAM_REF_REGEX = /^N[OBPSDRWT]\d{6}[A-Z0-9]{6}$/i;
const NGAM_BOOKING_REF_REGEX = /^NB\d{6}[A-Z0-9]{6}$/i;
const NGAM_ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

function mytDatePart(dateInput?: string | number | Date | null): string {
  const baseMs = dateInput ? new Date(dateInput).getTime() : Date.now();
  const safeMs = Number.isFinite(baseMs) ? baseMs : Date.now();
  const myt = new Date(safeMs + 8 * 3600 * 1000);
  const yy = String(myt.getUTCFullYear() % 100).padStart(2, "0");
  const mm = String(myt.getUTCMonth() + 1).padStart(2, "0");
  const dd = String(myt.getUTCDate()).padStart(2, "0");
  return `${yy}${mm}${dd}`;
}

function code6FromId(rawId: string): string {
  const clean = String(rawId || "").trim().replace(/#/g, "");
  if (NGAM_REF_REGEX.test(clean)) {
    return clean.slice(8).toUpperCase();
  }
  const hex = clean.replace(/-/g, "").toLowerCase();
  if (hex.length >= 12 && /^[0-9a-f]+$/.test(hex.slice(0, 12))) {
    let out = "";
    for (let i = 0; i < 6; i++) {
      const byteVal = parseInt(hex.slice(i * 2, i * 2 + 2), 16) || 0;
      out += NGAM_ALPHABET[byteVal % 32];
    }
    return out;
  }
  const alnum = clean.replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  return alnum.length >= 6 ? alnum.slice(-6) : alnum.padEnd(6, "2");
}

/**
 * Format ID pesanan/tempahan kepada standard 14-aksara tanpa sempang:
 * - Pesanan (`NO`): `NO261123K7M9P2`
 * - Tempahan (`NB`): `NB261123H4W8X3`
 */
function formatChipDisplayReference(
  orderId: string,
  targetType = "order",
  createdAt?: string | null
): string {
  const clean = String(orderId || "").trim().replace(/#/g, "");
  if (NGAM_REF_REGEX.test(clean) || clean.toUpperCase().startsWith("RZRV-")) {
    return clean.toUpperCase();
  }
  const prefix = targetType === "booking" ? "NB" : "NO";
  if (UUID_REGEX.test(clean)) {
    return `${prefix}${mytDatePart(createdAt)}${code6FromId(clean)}`;
  }
  return clean.toUpperCase();
}

/**
 * Tukarkan rujukan 14-aksara (`NO...` / `NB...`) kembali kepada UUID penuh `orders.id` / `bookings.id`
 * sebelum dipanggil ke RPC `process_verified_chip_webhook`.
 */
async function resolveCanonicalReferenceId(
  rawRef: string,
  chipPurchaseId: string,
  fallbackOrderId = ""
): Promise<string> {
  // 1. Utamakan ikatan sah `chip_purchase_id` dalam pangkalan data (elak cross-target redirection)
  const cleanPurchaseId = String(chipPurchaseId || "").trim();
  if (cleanPurchaseId && /^[A-Za-z0-9_-]{8,80}$/.test(cleanPurchaseId)) {
    try {
      const { data: ord } = await supabase
        .from("orders")
        .select("id")
        .eq("chip_purchase_id", cleanPurchaseId)
        .maybeSingle();
      if (ord?.id) return String(ord.id);

      const { data: bk } = await supabase
        .from("bookings")
        .select("id")
        .filter("booking_metadata->>chip_purchase_id", "eq", cleanPurchaseId)
        .maybeSingle();
      if (bk?.id) return String(bk.id);
    } catch (lookupErr) {
      console.warn("[payment-webhook] Canonical reference lookup warning:", lookupErr);
    }
  }

  // 2. Seterusnya guna `rawRef` dari CHIP (ditandatangani oleh X-Signature), baru fallbackOrderId
  const candidates = [String(rawRef || "").trim(), String(fallbackOrderId || "").trim()];
  for (const cand of candidates) {
    if (cand && (UUID_REGEX.test(cand) || /^RZRV-[A-Za-z0-9_-]{4,40}$/.test(cand))) {
      return cand;
    }
  }

  for (const cand of candidates) {
    if (cand && NGAM_BOOKING_REF_REGEX.test(cand)) {
      try {
        const upperCand = cand.toUpperCase();
        const { data: bkByCode } = await supabase
          .from("bookings")
          .select("id")
          .or(`booking_metadata->>booking_id.eq.${upperCand},booking_metadata->>short_ref.eq.${upperCand}`)
          .maybeSingle();
        if (bkByCode?.id) return String(bkByCode.id);
      } catch (_) {}
    }
  }

  return String(rawRef || fallbackOrderId || "").trim();
}

/**
 * Builds the strict `payment_method_whitelist` sent to CHIP Collect `POST /purchases/`.
 *
 * Active Wajib (Core Reliable B2C):
 * - DuitNow QR channel: `["duitnow_qr"]`
 * - FPX / Card channel: `["fpx", "visa", "mastercard", "maestro"]`
 *
 * Ready-to-launch optional channels (toggle via Supabase Edge Function Secrets = `"true"`):
 * - `CHIP_ENABLE_WALLET_PAY=true` -> `mpgs_apple_pay`, `mpgs_google_pay`
 * - `CHIP_ENABLE_EWALLETS=true`   -> `razer_tng`, `razer_grabpay`, `shopee_pay`
 * - `CHIP_ENABLE_SPAYLATER=true`  -> `spaylater`
 *
 * Permanently excluded (unsuitable for B2C instant checkout):
 * - `fpx_b2b1` (corporate maker-checker approval delays)
 * - `razer_atome` (5.3% + 8% SST fee)
 * - `crypto` (low B2C adoption & network-error refund risk)
 */
function buildChipPaymentMethodWhitelist(paymentChannel: string): string[] {
  const ch = String(paymentChannel || "").trim().toLowerCase();
  const enableWalletPay = Deno.env.get("CHIP_ENABLE_WALLET_PAY") === "true";
  const enableEwallets = Deno.env.get("CHIP_ENABLE_EWALLETS") === "true";
  const enableSpaylater = Deno.env.get("CHIP_ENABLE_SPAYLATER") === "true";

  if (ch === "duitnow" || ch === "duitnow_qr" || ch === "dnqr") {
    return ["duitnow_qr"];
  }

  const whitelist: string[] = ["fpx", "visa", "mastercard", "maestro"];

  if (enableWalletPay) {
    whitelist.push("mpgs_apple_pay", "mpgs_google_pay");
  }
  if (enableEwallets) {
    whitelist.push("razer_tng", "razer_grabpay", "shopee_pay");
  }
  if (enableSpaylater) {
    whitelist.push("spaylater");
  }

  return whitelist;
}

/**
 * Normalizes raw CHIP-IN Asia payment_method tokens strictly to official
 * CHIP Collect Online Payment methods:
 * - FPX: `fpx`, `fpx_b2b1`
 * - Cards & Fast Checkout: `visa`, `mastercard`, `maestro`, `card`, `google_pay`, `apple_pay`
 * - DuitNow QR: `duitnow_qr` (`dnqr`)
 * - E-Wallets: `tng`, `grabpay`, `shopeepay` (`shopee_pay` / `razer_shopeepay`), `maybankqr`, `boost`
 * - BNPL: `atome`, `spaylater`
 * - Stablecoin: `crypto`
 */
async function normalizeChipPaymentMethod(
  chipData: Record<string, unknown> | null | undefined,
  canonicalRefId?: string
): Promise<string> {
  const tx = (chipData?.transaction_data ?? {}) as Record<string, unknown>;
  const extra = (tx?.extra ?? {}) as Record<string, unknown>;
  const payment = (chipData?.payment ?? {}) as Record<string, unknown>;

  // Priority: CHIP's exact `tx.payment_method` FIRST (so `mpgs_google_pay` / `mpgs_apple_pay`
  // isn't shadowed by underlying `extra.card_brand` like `visa`/`mastercard`).
  const rawCandidates = [
    tx.payment_method,
    extra.payment_method,
    extra.channel,
    payment.payment_type,
    chipData?.payment_method,
    extra.card_brand,
  ]
    .map((v) => String(v || "").trim().toLowerCase())
    .filter((v) => v.length > 0);

  const genericWrappers = new Set([
    "razer",
    "razerpay",
    "rms",
    "molpay",
    "chip",
    "chip_online",
    "chip_asia",
    "online",
    "purchase",
    "payment",
    "mpgs",
  ]);

  for (const cand of rawCandidates) {
    // 1. Fast Checkout Wallets (check BEFORE card brands)
    if (
      cand === "mpgs_google_pay" ||
      cand === "google_pay" ||
      cand === "googlepay" ||
      cand.includes("google_pay") ||
      cand.includes("google pay") ||
      cand.includes("googlepay")
    ) {
      return "google_pay";
    }
    if (
      cand === "mpgs_apple_pay" ||
      cand === "apple_pay" ||
      cand === "applepay" ||
      cand.includes("apple_pay") ||
      cand.includes("apple pay") ||
      cand.includes("applepay")
    ) {
      return "apple_pay";
    }

    // 2. BNPL (check SPayLater BEFORE ShopeePay)
    if (cand === "spaylater" || cand === "razer_spaylater" || cand.includes("spaylater")) {
      return "spaylater";
    }
    if (cand === "razer_atome" || cand === "atome" || cand.includes("atome")) {
      return "atome";
    }

    // 3. Maybank QRPay (check BEFORE generic DuitNow QR)
    if (
      cand === "razer_maybankqr" ||
      cand === "maybankqr" ||
      cand === "maybank_qr" ||
      cand.includes("maybankqr") ||
      cand.includes("maybank_qr")
    ) {
      return "maybankqr";
    }

    // 4. DuitNow QR (CHIP official tokens: `dnqr`, `duitnow_qr`)
    if (
      cand === "dnqr" ||
      cand === "dn_qr" ||
      cand === "duitnow_qr" ||
      cand === "duitnowqr" ||
      cand === "duitnow" ||
      cand.includes("dnqr") ||
      cand.includes("duitnow_qr") ||
      cand.includes("duitnow qr")
    ) {
      return "duitnow_qr";
    }

    // 5. FPX B2B1 (check BEFORE FPX B2C)
    if (cand === "fpx_b2b1" || cand === "fpx_b2b" || (cand.includes("fpx") && cand.includes("b2b"))) {
      return "fpx_b2b1";
    }

    // 6. FPX B2C
    if (cand === "fpx" || cand === "fpx_b2c" || cand.includes("fpx")) {
      return "fpx";
    }

    // 7. E-Wallets supported by CHIP
    if (cand === "razer_tng" || cand === "tng" || cand.includes("touch") || cand.includes("tng")) {
      return "tng";
    }
    if (cand === "razer_grabpay" || cand === "grabpay" || cand.includes("grab")) {
      return "grabpay";
    }
    if (
      cand === "shopee_pay" ||
      cand === "razer_shopeepay" ||
      cand === "shopeepay" ||
      cand.includes("shopee")
    ) {
      return "shopeepay";
    }
    if (cand === "razer_boost" || cand === "boost" || cand.includes("boost")) {
      return "boost";
    }

    // 8. Credit & Debit Cards supported by CHIP (Visa, Mastercard, Maestro)
    if (cand === "visa" || cand.includes("visa")) return "visa";
    if (cand === "mastercard" || cand.includes("master")) return "mastercard";
    if (cand === "maestro" || cand.includes("maestro")) return "maestro";
    if (cand === "card" || cand === "credit_card" || cand === "debit_card" || cand.includes("card")) {
      return "card";
    }

    // 9. Stablecoin / Crypto supported by CHIP
    if (cand === "crypto" || cand.includes("crypto") || cand.includes("usdt") || cand.includes("usdc") || cand.includes("btc")) {
      return "crypto";
    }
  }

  // 10. Preserve any unknown non-generic CHIP token (strip internal gateway prefixes)
  for (const cand of rawCandidates) {
    if (!genericWrappers.has(cand)) {
      const cleaned = cand.replace(/^(mpgs_|razer_|rms_|chip_|molpay_)/, "").trim();
      if (cleaned.length > 0 && !genericWrappers.has(cleaned)) {
        return cleaned;
      }
    }
  }

  // 11. Last-resort fallback ONLY when CHIP returned generic/empty wrapper
  if (canonicalRefId && UUID_REGEX.test(canonicalRefId)) {
    try {
      const { data: ord } = await supabase
        .from("orders")
        .select("payment_method")
        .eq("id", canonicalRefId)
        .maybeSingle();
      const existing = String(ord?.payment_method || "").trim().toLowerCase();
      if (existing === "duitnow" || existing === "duitnow_qr") return "duitnow_qr";
      if (existing === "fpx") return "fpx";
    } catch (_) {}
  }

  return "online";
}

/**
 * Atomically deducts physical product stock for a paid order on the server
 * (covers Web same-tab redirects, CHIP webhooks, and mobile in-app browser).
 * Idempotent via `orders.stock_deducted`.
 */
async function deductOrderStockSafely(orderId: string): Promise<void> {
  if (!orderId || !UUID_REGEX.test(orderId)) return;
  try {
    const { error } = await supabase.rpc("deduct_order_stock", {
      p_order_id: orderId,
    });
    if (error) {
      // Fallback using service_role if migration hasn't been executed yet
      const { data: ord } = await supabase
        .from("orders")
        .select("id, status")
        .eq("id", orderId)
        .maybeSingle();
      if (!ord || String(ord.status || "").toLowerCase() === "cancelled") return;
      console.warn("[payment-webhook] deduct_order_stock RPC not ready yet:", error.message);
    }
  } catch (err) {
    console.warn("[payment-webhook] deductOrderStockSafely warning:", err);
  }
}

serve(async (req: Request) => {
  const corsHeaders = buildCorsHeaders(req);

  // Handle CORS preflight for Flutter Web
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }

  try {
    const rawBody = await req.text();
    const xSignature =
      req.headers.get("x-signature") ||
      req.headers.get("X-Signature") ||
      req.headers.get("x-chip-signature") ||
      "";

    // Pre-parse Cryptographic Signature Verification if X-Signature header is present
    let isWebhookSignatureVerified = false;
    if (xSignature) {
      isWebhookSignatureVerified = await verifyChipSignature(
        rawBody,
        xSignature,
        chipPublicKeyPem
      );
      if (!isWebhookSignatureVerified) {
        console.error("[payment-webhook] REJECTED before JSON.parse: Invalid X-Signature");
        return new Response(
          JSON.stringify({ error: "Invalid webhook cryptographic signature" }),
          { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
    }

    const payload = JSON.parse(rawBody || "{}");

    // =========================================================================
    // MOD 1: CREATE CHIP PURCHASE (STRICT JWT + OWNERSHIP + FAIL-CLOSED RPC)
    // =========================================================================
    if (payload.action === "create_purchase") {
      const caller = await authenticateCaller(req);
      if (!caller.ok) {
        return new Response(JSON.stringify({ error: caller.error }), {
          status: caller.status,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      if (!chipApiKey) {
        return new Response(
          JSON.stringify({ error: "Gerbang pembayaran belum dikonfigurasi." }),
          { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const orderId = String(payload.order_id || payload.reference || "").trim();
      const paymentChannel = String(payload.payment_channel || "fpx").toLowerCase();

      if (!orderId) {
        return new Response(
          JSON.stringify({ error: "order_id diperlukan untuk pengiraan harga di pelayan (server-side)." }),
          { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const ownership = await verifyTargetOwnership(caller.userId, caller.isSuperAdmin, orderId);
      if (!ownership.found) {
        return new Response(
          JSON.stringify({ error: "Pesanan atau tempahan tidak ditemui." }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
      if (!ownership.allowed) {
        return new Response(
          JSON.stringify({ error: "Akses ditolak: Anda tidak mempunyai kebenaran untuk transaksi ini." }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // 1. Kira & kunci harga sebenar di PostgreSQL secara FAIL-CLOSED (tiada fallback harga senyap!)
      const { data: rpcCalcData, error: calcErr } = await supabase.rpc(
        "calculate_and_lock_order_for_chip",
        {
          p_order_id: ownership.canonicalId || orderId,
          p_payment_channel: paymentChannel,
        }
      );

      if (calcErr || !rpcCalcData) {
        const errMsg = calcErr?.message || "Gagal mengira jumlah pesanan di pelayan.";
        const alreadyPaid = errMsg.toLowerCase().includes("telah pun dibayar");
        const isConflict =
          alreadyPaid ||
          errMsg.toLowerCase().includes("dibatalkan") ||
          errMsg.toLowerCase().includes("tamat tempoh");
        return new Response(
          JSON.stringify({
            error: errMsg,
            ...(alreadyPaid ? { already_paid: true, status: "paid" } : {}),
          }),
          { status: isConflict ? 409 : 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const calcData = rpcCalcData as Record<string, unknown>;

      const verifiedCents = Number(calcData.total_cents);
      if (!Number.isInteger(verifiedCents) || verifiedCents < 1) {
        return new Response(
          JSON.stringify({ error: "Jumlah pesanan tidak sah untuk pembayaran dalam talian." }),
          { status: 422, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // Perlindungan Had Minima FPX: Perbankan FPX & Kad memerlukan minima RM 10.00 (1000 sen)
      if (paymentChannel === "fpx" && verifiedCents < 1000) {
        return new Response(
          JSON.stringify({ error: "Perbankan dalam talian FPX memerlukan pesanan minima RM 10.00. Sila gunakan DuitNow QR atau Tunai." }),
          { status: 422, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      // 2. ANTI-DOUBLE-PAYMENT IDEMPOTENCY:
      // Semak sama ada pesanan/tempahan ini sudah mempunyai chip_purchase_id aktif di CHIP Asia.
      // Jika sudah 'paid' -> terus sahkan & pulangkan status 'paid'.
      // Jika masih aktif ('created'/'viewed'/'pending') dengan jumlah sama -> guna semula purchase sedia ada!
      let existingPurchaseId = "";
      let existingBookingMeta: Record<string, unknown> | null = null;
      const resolvedBookingUuid = String(calcData.booking_uuid || calcData.booking_id || "").trim();

      if (calcData.target_type === "order" && calcData.order_id) {
        const { data: existingOrd } = await supabase
          .from("orders")
          .select("chip_purchase_id, status, payment_status")
          .eq("id", calcData.order_id)
          .maybeSingle();
        if (existingOrd) {
          if (String(existingOrd.payment_status || "").toLowerCase() === "paid") {
            return new Response(
              JSON.stringify({
                id: existingOrd.chip_purchase_id || "",
                status: "paid",
                already_paid: true,
                purchase: { total: verifiedCents },
              }),
              { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
            );
          }
          if (String(existingOrd.status || "").toLowerCase() === "cancelled") {
            return new Response(
              JSON.stringify({ error: "Pesanan ini telah dibatalkan." }),
              { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } }
            );
          }
          existingPurchaseId = String(existingOrd.chip_purchase_id || "").trim();
        }
      } else if (calcData.target_type === "booking" && resolvedBookingUuid) {
        const { data: existingBk } = await supabase
          .from("bookings")
          .select("status, booking_metadata")
          .eq("id", resolvedBookingUuid)
          .maybeSingle();
        if (existingBk) {
          if (["cancelled", "rejected", "no_show"].includes(String(existingBk.status || "").toLowerCase())) {
            return new Response(
              JSON.stringify({ error: "Tempahan ini telah dibatalkan atau tamat tempoh." }),
              { status: 409, headers: { ...corsHeaders, "Content-Type": "application/json" } }
            );
          }
          if (existingBk.booking_metadata && typeof existingBk.booking_metadata === "object") {
            existingBookingMeta = existingBk.booking_metadata as Record<string, unknown>;
            if (String(existingBookingMeta.payment_status || "").toLowerCase() === "paid") {
              return new Response(
                JSON.stringify({
                  id: String(existingBookingMeta.chip_purchase_id || ""),
                  status: "paid",
                  already_paid: true,
                  purchase: { total: verifiedCents },
                }),
                { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
              );
            }
            existingPurchaseId = String(existingBookingMeta.chip_purchase_id || "").trim();
          }
        }
      }

      if (existingPurchaseId) {
        try {
          const checkRes = await fetch(`${CHIP_BASE_URL}/purchases/${existingPurchaseId}/`, {
            method: "GET",
            headers: {
              Authorization: `Bearer ${chipApiKey}`,
              "Content-Type": "application/json",
            },
          });
          if (checkRes.ok) {
            const existingChip = await checkRes.json();
            const existingStatus = String(existingChip.status || "").toLowerCase();
            const existingTotal = Number(existingChip.purchase?.total || 0);

            if (existingStatus === "paid") {
              const refId = await resolveCanonicalReferenceId(
                String(existingChip.reference || ""),
                String(existingChip.id || existingPurchaseId),
                orderId
              );
              const payMethod = await normalizeChipPaymentMethod(existingChip, refId);
              if (refId && existingTotal > 0) {
                const { data: settleData } = await supabase.rpc("process_verified_chip_webhook", {
                  p_chip_purchase_id: String(existingChip.id || existingPurchaseId),
                  p_event_type: "purchase.paid",
                  p_reference_id: refId,
                  p_paid_cents: Math.round(existingTotal),
                  p_payment_method: payMethod,
                  p_raw_payload: existingChip,
                });
                if (settleData?.target_type === "booking" && settleData?.booking_id) {
                  await supabase
                    .from("bookings")
                    .update({ status: "pending" })
                    .eq("id", settleData.booking_id)
                    .eq("status", "holding");
                } else {
                  await deductOrderStockSafely(String(settleData?.order_id || refId));
                }
              }
              return new Response(
                JSON.stringify(sanitizeChipResponseForClient(existingChip, { status: "paid", already_paid: true })),
                { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
              );
            }

            // Reuse active unpaid CHIP purchase with identical total & payment_method_whitelist
            // so switching between DuitNow QR and FPX/Card always creates a matching checkout!
            const requestedWhitelist = buildChipPaymentMethodWhitelist(paymentChannel);
            const existingWhitelistKey = Array.isArray(existingChip.payment_method_whitelist)
              ? existingChip.payment_method_whitelist
                  .map((m: unknown) => String(m).trim().toLowerCase())
                  .sort()
                  .join(",")
              : "";
            const requestedWhitelistKey = [...requestedWhitelist]
              .map((m) => m.trim().toLowerCase())
              .sort()
              .join(",");

            if (
              ["created", "viewed", "pending", "pending_execute"].includes(existingStatus) &&
              existingTotal === verifiedCents &&
              existingChip.checkout_url &&
              existingWhitelistKey === requestedWhitelistKey
            ) {
              return new Response(
                JSON.stringify(sanitizeChipResponseForClient(existingChip, { reused: true })),
                { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
              );
            }
          }
        } catch (reuseErr) {
          console.warn("[payment-webhook] Existing purchase check warning:", reuseErr);
        }
      }

      const orderTitle = payload.order_title || `Pesanan ${calcData.business_name || "Ngam"}`;
      let clientEmail = (payload.client_email || "").toString().trim();
      if (!clientEmail || clientEmail === "pelanggan@ngam.dev" || clientEmail === "customer@ngam.dev") {
        try {
          let ownerUid: string | null = null;
          if (calcData.target_type === "booking" && resolvedBookingUuid) {
            const { data: bRow } = await supabase
              .from("bookings")
              .select("customer_id")
              .eq("id", resolvedBookingUuid)
              .maybeSingle();
            ownerUid = bRow?.customer_id || null;
          } else if (orderId) {
            const { data: oRow } = await supabase
              .from("orders")
              .select("owner_user_id")
              .eq("id", orderId)
              .maybeSingle();
            ownerUid = oRow?.owner_user_id || null;
          }
          if (ownerUid) {
            const { data: uRes } = await supabase.auth.admin.getUserById(ownerUid);
            if (uRes?.user?.email) {
              clientEmail = uRes.user.email.trim();
            }
          }
        } catch (_) {}
      }
      if (!clientEmail) clientEmail = "pelanggan@ngam.dev";
      const clientName = payload.client_name || "Pelanggan Ngam";
      const clientPhone = payload.client_phone || "+601115892468";

      const canonicalTargetId = String(
        calcData.order_id || calcData.booking_uuid || calcData.booking_id || orderId
      ).trim();
      const chipDisplayRef = formatChipDisplayReference(
        orderId,
        String(calcData.target_type || "order")
      );
      const webhookCallbackUrl = `${supabaseUrl}/functions/v1/payment-webhook?order_id=${encodeURIComponent(canonicalTargetId)}`;

      // Bina senarai item terperinci untuk resit e-mel percuma CHIP Asia (jumlah mesti tepat = verifiedCents)
      let chipProducts: Array<{ name: string; price: number; quantity: number; discount?: number }> = [
        {
          name: orderTitle,
          price: verifiedCents, // Authoritative server-calculated integer cents
          quantity: 1,
        },
      ];

      if (calcData.target_type === "order" && calcData.order_id) {
        try {
          const { data: orderItems } = await supabase
            .from("order_items")
            .select("product_name, quantity, unit_price, subtotal")
            .eq("order_id", calcData.order_id);

          if (Array.isArray(orderItems) && orderItems.length > 0) {
            const parsedItems: Array<{ name: string; price: number; quantity: number; discount?: number }> = [];
            let itemsSumCents = 0;

            for (const item of orderItems) {
              const name = String(item.product_name || "Item").trim().slice(0, 250);
              const qty = Math.max(1, Math.round(Number(item.quantity || 1)));
              const subNum = Number(item.subtotal);
              const unitNum = Number(item.unit_price);
              let unitCents = 0;
              if (Number.isFinite(unitNum) && unitNum > 0) {
                unitCents = Math.round(unitNum * 100);
              } else if (Number.isFinite(subNum) && subNum > 0) {
                unitCents = Math.round((subNum / qty) * 100);
              }
              if (unitCents > 0) {
                parsedItems.push({ name, price: unitCents, quantity: qty });
                itemsSumCents += unitCents * qty;
              }
            }

            const shippingCents = Math.max(0, Math.round(Number(calcData.shipping_fee_cents || 0)));
            if (shippingCents > 0) {
              parsedItems.push({
                name: "Caj Penghantaran Kurier",
                price: shippingCents,
                quantity: 1,
              });
              itemsSumCents += shippingCents;
            }

            if (parsedItems.length > 0) {
              if (itemsSumCents === verifiedCents) {
                chipProducts = parsedItems;
              } else if (itemsSumCents < verifiedCents) {
                // Tambah baris caj penghantaran / cukai supaya jumlah sepadan tepat
                parsedItems.push({
                  name: "Caj Penghantaran / Servis",
                  price: verifiedCents - itemsSumCents,
                  quantity: 1,
                });
                chipProducts = parsedItems;
              } else {
                // Ada diskaun baucar: agihkan diskaun ke item supaya jumlah = verifiedCents
                let remainingDiscount = itemsSumCents - verifiedCents;
                for (const p of parsedItems) {
                  if (remainingDiscount <= 0) break;
                  const lineTotal = p.price * p.quantity;
                  const apply = Math.min(remainingDiscount, lineTotal - 1);
                  if (apply > 0) {
                    p.discount = apply;
                    remainingDiscount -= apply;
                  }
                }
                if (remainingDiscount === 0) {
                  chipProducts = parsedItems;
                }
              }
            }
          }
        } catch (itemErr) {
          console.warn("[payment-webhook] Itemized CHIP products fallback:", itemErr);
        }
      }

      const defaultCustomerOrigin = resolveDefaultCustomerOrigin(req);

      const chipPayload: Record<string, unknown> = {
        brand_id: chipBrandId,
        reference: chipDisplayRef,
        send_receipt: true,
        payment_method_whitelist: buildChipPaymentMethodWhitelist(paymentChannel),
        client: {
          email: clientEmail,
          full_name: clientName,
          phone: clientPhone,
        },
        purchase: {
          currency: "MYR",
          notes: `${calcData.business_name || "Ngam"} • ${chipDisplayRef}`,
          products: chipProducts,
        },
        success_callback: webhookCallbackUrl,
        success_redirect: sanitizeRedirectUrl(
          payload.success_redirect,
          `${defaultCustomerOrigin}/receipt/success?order_id=${encodeURIComponent(orderId)}`,
        ),
        failure_redirect: sanitizeRedirectUrl(
          payload.failure_redirect,
          `${defaultCustomerOrigin}/receipt/failed?order_id=${encodeURIComponent(orderId)}`,
        ),
        cancel_redirect: sanitizeRedirectUrl(
          payload.cancel_redirect,
          `${defaultCustomerOrigin}/receipt/cancel?order_id=${encodeURIComponent(orderId)}`,
        ),
      };

      const chipRes = await fetch(`${CHIP_BASE_URL}/purchases/`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${chipApiKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(chipPayload),
      });

      const chipData = await chipRes.json();

      if (chipRes.ok && chipData.id) {
        if (calcData.target_type === "order" && calcData.order_id) {
          await supabase
            .from("orders")
            .update({ chip_purchase_id: String(chipData.id) })
            .eq("id", calcData.order_id);
        } else if (calcData.target_type === "booking" && resolvedBookingUuid) {
          const { data: freshBk } = await supabase
            .from("bookings")
            .select("booking_metadata")
            .eq("id", resolvedBookingUuid)
            .maybeSingle();
          const freshMeta = (freshBk?.booking_metadata && typeof freshBk.booking_metadata === "object")
            ? freshBk.booking_metadata as Record<string, unknown>
            : (existingBookingMeta || {});
          await supabase
            .from("bookings")
            .update({
              booking_metadata: {
                ...freshMeta,
                chip_purchase_id: String(chipData.id),
                expected_amount_cents: verifiedCents,
              },
            })
            .eq("id", resolvedBookingUuid);
        }
      }

      const safeCreateResp = chipRes.ok
        ? sanitizeChipResponseForClient(chipData as Record<string, unknown>)
        : { error: "Gagal memulakan sesi pembayaran CHIP." };

      return new Response(JSON.stringify(safeCreateResp), {
        status: chipRes.status,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // =========================================================================
    // MOD 2: CHECK CHIP PURCHASE STATUS (STRICT JWT + OWNERSHIP)
    // =========================================================================
    if (payload.action === "check_status") {
      const caller = await authenticateCaller(req);
      if (!caller.ok) {
        return new Response(JSON.stringify({ error: caller.error }), {
          status: caller.status,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      const purchaseId = String(payload.purchase_id || "").trim();
      const reqOrderId = String(payload.order_id || "").trim();
      if (!purchaseId || !chipApiKey || !/^[A-Za-z0-9_-]{8,80}$/.test(purchaseId)) {
        return new Response(JSON.stringify({ status: "pending" }), {
          status: 200,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      const ownership = await verifyTargetOwnership(
        caller.userId,
        caller.isSuperAdmin,
        reqOrderId,
        purchaseId,
      );
      if (!ownership.allowed) {
        return new Response(
          JSON.stringify({ error: "Akses ditolak: Anda tidak mempunyai kebenaran untuk menyemak transaksi ini." }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      const chipRes = await fetch(`${CHIP_BASE_URL}/purchases/${purchaseId}/`, {
        method: "GET",
        headers: {
          Authorization: `Bearer ${chipApiKey}`,
          "Content-Type": "application/json",
        },
      });

      const chipData = await chipRes.json();

      if (chipRes.ok && String(chipData.status || "").toLowerCase() === "paid") {
        const refId = await resolveCanonicalReferenceId(
          String(chipData.reference || ""),
          String(chipData.id || purchaseId),
          ownership.canonicalId || reqOrderId
        );
        const paidCents =
          typeof chipData.purchase?.total === "number"
            ? Math.round(chipData.purchase.total)
            : 0;
        const payMethod = await normalizeChipPaymentMethod(chipData, refId);

        if (refId && paidCents > 0) {
          const { data: settleData, error: settleErr } = await supabase.rpc(
            "process_verified_chip_webhook",
            {
              p_chip_purchase_id: String(chipData.id || purchaseId),
              p_event_type: "purchase.paid",
              p_reference_id: refId,
              p_paid_cents: paidCents,
              p_payment_method: payMethod,
              p_raw_payload: chipData,
            }
          );
          if (settleErr) {
            console.warn("[payment-webhook] check_status settlement warning:", settleErr.message);
          } else if (settleData?.target_type === "booking" && settleData?.booking_id) {
            await supabase
              .from("bookings")
              .update({ status: "pending" })
              .eq("id", settleData.booking_id)
              .eq("status", "holding");
          } else {
            await deductOrderStockSafely(String(settleData?.order_id || refId));
          }
        }
      }

      const safeStatusPayload = sanitizeChipResponseForClient(chipData as Record<string, unknown>);

      return new Response(JSON.stringify(safeStatusPayload), {
        status: chipRes.status,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // =========================================================================
    // MOD 2B: CANCEL CHIP PURCHASE SAFELY (STRICT JWT + OWNERSHIP)
    // =========================================================================
    if (payload.action === "cancel_purchase") {
      const caller = await authenticateCaller(req);
      if (!caller.ok) {
        return new Response(JSON.stringify({ error: caller.error }), {
          status: caller.status,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      let purchaseId = String(payload.purchase_id || "").trim();
      const orderId = String(payload.order_id || "").trim();

      const ownership = await verifyTargetOwnership(
        caller.userId,
        caller.isSuperAdmin,
        orderId,
        purchaseId,
      );
      if (!ownership.found) {
        return new Response(
          JSON.stringify({ error: "Transaksi tidak ditemui." }),
          { status: 404, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }
      if (!ownership.allowed) {
        return new Response(
          JSON.stringify({ error: "Akses ditolak: Anda tidak mempunyai kebenaran untuk membatalkan transaksi ini." }),
          { status: 403, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      if (!purchaseId && ownership.canonicalId) {
        if (ownership.targetType === "order") {
          const { data: ord } = await supabase
            .from("orders")
            .select("chip_purchase_id")
            .eq("id", ownership.canonicalId)
            .maybeSingle();
          purchaseId = String(ord?.chip_purchase_id || "").trim();
        } else if (ownership.targetType === "booking") {
          const { data: bk } = await supabase
            .from("bookings")
            .select("booking_metadata")
            .eq("id", ownership.canonicalId)
            .maybeSingle();
          const bkMeta = (bk?.booking_metadata && typeof bk.booking_metadata === "object")
            ? bk.booking_metadata as Record<string, unknown>
            : {};
          purchaseId = String(bkMeta.chip_purchase_id || "").trim();
        }
      }

      if (!purchaseId || !chipApiKey) {
        return new Response(JSON.stringify({ status: "cancelled", cancelled: true }), {
          status: 200,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      const statusRes = await fetch(`${CHIP_BASE_URL}/purchases/${purchaseId}/`, {
        method: "GET",
        headers: {
          Authorization: `Bearer ${chipApiKey}`,
          "Content-Type": "application/json",
        },
      });
      const statusData = statusRes.ok ? await statusRes.json() : null;
      const currentStatus = String(statusData?.status || "").toLowerCase();

      if (currentStatus === "paid") {
        const refId = await resolveCanonicalReferenceId(
          String(statusData?.reference || ""),
          String(statusData?.id || purchaseId),
          ownership.canonicalId || orderId
        );
        const paidCents =
          typeof statusData?.purchase?.total === "number"
            ? Math.round(statusData.purchase.total)
            : 0;
        const payMethod = await normalizeChipPaymentMethod(statusData, refId);

        if (refId && paidCents > 0) {
          const { data: settleData } = await supabase.rpc("process_verified_chip_webhook", {
            p_chip_purchase_id: String(statusData.id || purchaseId),
            p_event_type: "purchase.paid",
            p_reference_id: refId,
            p_paid_cents: paidCents,
            p_payment_method: payMethod,
            p_raw_payload: statusData,
          });
          if (settleData?.target_type === "booking" && settleData?.booking_id) {
            await supabase
              .from("bookings")
              .update({ status: "pending" })
              .eq("id", settleData.booking_id)
              .eq("status", "holding");
          } else {
            await deductOrderStockSafely(String(settleData?.order_id || refId));
          }
        }

        return new Response(
          JSON.stringify({ status: "paid", already_paid: true, cancelled: false, id: purchaseId }),
          { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      try {
        await fetch(`${CHIP_BASE_URL}/purchases/${purchaseId}/cancel/`, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${chipApiKey}`,
            "Content-Type": "application/json",
          },
        });
      } catch (cancelErr) {
        console.warn("[payment-webhook] CHIP cancel API warning:", cancelErr);
      }

      return new Response(
        JSON.stringify({ status: "cancelled", cancelled: true, id: purchaseId }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // =========================================================================
    // MOD 3: HARDENED WEBHOOK CALLBACK DARIPADA CHIP ASIA (RSA-SHA256 + IDEMPOTENT)
    // =========================================================================
    if (!isWebhookSignatureVerified) {
      console.error("[payment-webhook] REJECTED: Missing or unverified X-Signature on webhook callback");
      return new Response(
        JSON.stringify({ error: "Missing or invalid X-Signature header" }),
        { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const chipPurchaseId: string = String(payload.id || "").trim();
    const reqQueryOrderId: string = (() => {
      try {
        return new URL(req.url).searchParams.get("order_id") || "";
      } catch (_) {
        return "";
      }
    })();
    const rawTargetId: string = String(
      payload.reference ||
      payload.order_id ||
      payload.booking_id ||
      payload.metadata?.order_id ||
      ""
    ).trim();
    const targetId: string = await resolveCanonicalReferenceId(
      rawTargetId,
      chipPurchaseId,
      reqQueryOrderId
    );
    const statusRaw: string = String(payload.status || payload.payment_status || "").toLowerCase();
    const eventType: string = String(payload.event_type || `purchase.${statusRaw}`);
    const paidCents: number =
      typeof payload.purchase?.total === "number"
        ? Math.round(payload.purchase.total)
        : -1;
    const paymentMethod: string = await normalizeChipPaymentMethod(payload, targetId);

    if (!chipPurchaseId || !targetId) {
      return new Response(
        JSON.stringify({ error: "Missing CHIP purchase.id or reference" }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    if (statusRaw !== "paid") {
      return new Response(
        JSON.stringify({ received: true, status: statusRaw, action: "ignored" }),
        { status: 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    if (paidCents <= 0) {
      return new Response(
        JSON.stringify({ error: "Invalid paid amount in cents" }),
        { status: 422, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const { data: settlementResult, error: rpcErr } = await supabase.rpc(
      "process_verified_chip_webhook",
      {
        p_chip_purchase_id: chipPurchaseId,
        p_event_type: eventType,
        p_reference_id: targetId,
        p_paid_cents: paidCents,
        p_payment_method: paymentMethod,
        p_raw_payload: payload,
      }
    );

    if (rpcErr) {
      console.error("[payment-webhook] Settlement RPC error:", rpcErr.message);
      const statusCode = rpcErr.message.includes("Amount mismatch") ? 422 : 500;
      return new Response(
        JSON.stringify({ error: statusCode === 422 ? "Amount mismatch" : "Settlement processing failed" }),
        { status: statusCode, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    if (settlementResult?.target_type === "booking" && settlementResult?.booking_id) {
      await supabase
        .from("bookings")
        .update({ status: "pending" })
        .eq("id", settlementResult.booking_id)
        .eq("status", "holding");
    } else {
      await deductOrderStockSafely(String(settlementResult?.order_id || targetId));
    }

    return new Response(JSON.stringify(settlementResult), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error("[payment-webhook] Error:", err);
    return new Response(JSON.stringify({ error: "Internal server error" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
