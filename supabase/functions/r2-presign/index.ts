// =============================================================================
// Supabase Edge Function: r2-presign (Hardened Presigned PUT + Authenticated DELETE)
// Zero external dependencies — uses native Web Crypto API (AWS SigV4).
// Security Guarantees:
//   - Strict MIME & extension whitelist (blocks html, htm, svg, js, mjs, etc.)
//   - Signs `content-type` & `host` in SigV4
//   - Restricts allowed folders & enforces ownership prefix (`u/<uid>/...` or `b/<bizId>/...`)
//   - Verifies object ownership / business membership / super_admin before DELETE (403 on cross-user)
//   - Restricts CORS to official Ngam origins & hides internal 500 details
// =============================================================================

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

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

const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const ALLOWED_TOP_FOLDERS = new Set([
  "feed",
  "feed_images",
  "feed_videos",
  "feed_comments",
  "feed_music",
  "feed_music_covers",
  "chat",
  "support-tickets",
  "disputes",
  "reviews",
  "avatars",
  "qrcodes",
  "products",
  "stay_rooms",
  "stay_gallery",
  "pet_vaccines",
  "courts",
  "businesses",
  "uploads",
  "menu",
  "services",
  "receipts",
]);

const BLOCKED_EXTENSIONS = new Set([
  "html",
  "htm",
  "xhtml",
  "svg",
  "svgz",
  "js",
  "mjs",
  "cjs",
  "ts",
  "jsx",
  "tsx",
  "xml",
  "php",
  "asp",
  "aspx",
  "jsp",
  "sh",
  "bat",
  "cmd",
  "exe",
  "dll",
  "wasm",
  "css",
]);

const MIME_TO_ALLOWED_EXTS: Record<string, { canonical: string; allowed: string[] }> = {
  "image/jpeg": { canonical: "jpg", allowed: ["jpg", "jpeg"] },
  "image/jpg": { canonical: "jpg", allowed: ["jpg", "jpeg"] },
  "image/png": { canonical: "png", allowed: ["png"] },
  "image/webp": { canonical: "webp", allowed: ["webp"] },
  "image/gif": { canonical: "gif", allowed: ["gif"] },
  "video/mp4": { canonical: "mp4", allowed: ["mp4"] },
  "video/quicktime": { canonical: "mov", allowed: ["mov"] },
  "video/webm": { canonical: "webm", allowed: ["webm"] },
  "audio/mpeg": { canonical: "mp3", allowed: ["mp3"] },
  "audio/mp3": { canonical: "mp3", allowed: ["mp3"] },
  "audio/mp4": { canonical: "m4a", allowed: ["m4a", "mp4"] },
  "audio/x-m4a": { canonical: "m4a", allowed: ["m4a"] },
  "audio/m4a": { canonical: "m4a", allowed: ["m4a"] },
  "audio/aac": { canonical: "aac", allowed: ["aac"] },
  "audio/wav": { canonical: "wav", allowed: ["wav"] },
  "audio/ogg": { canonical: "ogg", allowed: ["ogg"] },
  "application/pdf": { canonical: "pdf", allowed: ["pdf"] },
};

const enc = new TextEncoder();

function toHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

async function sha256Hex(data: string): Promise<string> {
  const hash = await crypto.subtle.digest("SHA-256", enc.encode(data));
  return toHex(hash);
}

async function hmacSha256(key: ArrayBuffer | Uint8Array, msg: string): Promise<ArrayBuffer> {
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    key,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  return crypto.subtle.sign("HMAC", cryptoKey, enc.encode(msg));
}

async function getSigningKey(secretKey: string, dateStamp: string): Promise<ArrayBuffer> {
  const kDate = await hmacSha256(enc.encode("AWS4" + secretKey), dateStamp);
  const kRegion = await hmacSha256(kDate, "auto");
  const kService = await hmacSha256(kRegion, "s3");
  return hmacSha256(kService, "aws4_request");
}

function encodeRfc3986Path(path: string): string {
  return path
    .split("/")
    .map((seg) =>
      encodeURIComponent(seg).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase())
    )
    .join("/");
}

async function createPresignedPutUrl(opts: {
  accountId: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  objectKey: string;
  contentType: string;
  expiresSeconds?: number;
}): Promise<string> {
  const now = new Date();
  const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const dateStamp = amzDate.slice(0, 8);
  const host = `${opts.accountId}.r2.cloudflarestorage.com`;
  const canonicalUri = `/${encodeRfc3986Path(opts.bucket)}/${encodeRfc3986Path(opts.objectKey)}`;
  const credentialScope = `${dateStamp}/auto/s3/aws4_request`;
  const expires = String(opts.expiresSeconds ?? 300);
  const signedHeaders = "content-type;host";

  const queryParams = new URLSearchParams({
    "X-Amz-Algorithm": "AWS4-HMAC-SHA256",
    "X-Amz-Credential": `${opts.accessKeyId}/${credentialScope}`,
    "X-Amz-Date": amzDate,
    "X-Amz-Expires": expires,
    "X-Amz-SignedHeaders": signedHeaders,
  });
  queryParams.sort();
  const canonicalQuery = queryParams.toString();

  const canonicalHeaders = `content-type:${opts.contentType}\nhost:${host}\n`;
  const canonicalRequest = [
    "PUT",
    canonicalUri,
    canonicalQuery,
    canonicalHeaders,
    signedHeaders,
    "UNSIGNED-PAYLOAD",
  ].join("\n");

  const stringToSign = [
    "AWS4-HMAC-SHA256",
    amzDate,
    credentialScope,
    await sha256Hex(canonicalRequest),
  ].join("\n");

  const signingKey = await getSigningKey(opts.secretAccessKey, dateStamp);
  const signature = toHex(await hmacSha256(signingKey, stringToSign));

  return `https://${host}${canonicalUri}?${canonicalQuery}&X-Amz-Signature=${signature}`;
}

async function deleteR2Object(opts: {
  accountId: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  objectKey: string;
}): Promise<boolean> {
  const now = new Date();
  const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const dateStamp = amzDate.slice(0, 8);
  const host = `${opts.accountId}.r2.cloudflarestorage.com`;
  const canonicalUri = `/${encodeRfc3986Path(opts.bucket)}/${encodeRfc3986Path(opts.objectKey)}`;
  const credentialScope = `${dateStamp}/auto/s3/aws4_request`;
  const payloadHash = await sha256Hex("");

  const canonicalHeaders = `host:${host}\nx-amz-content-sha256:${payloadHash}\nx-amz-date:${amzDate}\n`;
  const signedHeaders = "host;x-amz-content-sha256;x-amz-date";

  const canonicalRequest = [
    "DELETE",
    canonicalUri,
    "",
    canonicalHeaders,
    signedHeaders,
    payloadHash,
  ].join("\n");

  const stringToSign = [
    "AWS4-HMAC-SHA256",
    amzDate,
    credentialScope,
    await sha256Hex(canonicalRequest),
  ].join("\n");

  const signingKey = await getSigningKey(opts.secretAccessKey, dateStamp);
  const signature = toHex(await hmacSha256(signingKey, stringToSign));
  const authorization = `AWS4-HMAC-SHA256 Credential=${opts.accessKeyId}/${credentialScope}, SignedHeaders=${signedHeaders}, Signature=${signature}`;

  const resp = await fetch(`https://${host}${canonicalUri}`, {
    method: "DELETE",
    headers: {
      "x-amz-date": amzDate,
      "x-amz-content-sha256": payloadHash,
      Authorization: authorization,
    },
  });

  return resp.status === 204 || resp.status === 200 || resp.status === 404;
}

function sanitizeAndValidateFolder(raw: string): string | null {
  const cleaned = (raw || "feed")
    .trim()
    .replace(/\\/g, "/")
    .replace(/[^a-zA-Z0-9/_-]/g, "")
    .replace(/\/+/g, "/")
    .replace(/^\/+|\/+$/g, "");
  if (!cleaned || cleaned.includes("..")) return null;
  const segments = cleaned.split("/").filter(Boolean);
  if (segments.length === 0 || segments.length > 3) return null;
  if (!ALLOWED_TOP_FOLDERS.has(segments[0])) return null;
  return segments.join("/");
}

function validateMimeAndExt(
  fileName: string,
  rawMimeType: string,
): { mimeType: string; ext: string } | null {
  const mime = (rawMimeType || "").split(";")[0].trim().toLowerCase();
  const rule = MIME_TO_ALLOWED_EXTS[mime];
  if (!rule) return null;

  const parts = (fileName || "").trim().split(".");
  if (parts.length > 1) {
    const rawExt = parts.pop()!.toLowerCase().replace(/[^a-z0-9]/g, "");
    if (BLOCKED_EXTENSIONS.has(rawExt)) return null;
    if (rawExt && rule.allowed.includes(rawExt)) {
      return { mimeType: mime, ext: rawExt };
    }
  }
  return { mimeType: mime, ext: rule.canonical };
}

function extractObjectKeyFromUrl(url: string, publicBaseUrl: string): string | null {
  const cleanUrl = (url || "").trim().split("?")[0];
  const base = publicBaseUrl.replace(/\/+$/, "");
  if (!cleanUrl || !base || !cleanUrl.startsWith(base + "/")) return null;
  let key = "";
  try {
    key = decodeURIComponent(cleanUrl.slice(base.length + 1)).replace(/^\/+/, "");
  } catch {
    return null;
  }
  if (!key || key.includes("..") || key.includes("\\")) return null;
  return key;
}

async function isSuperAdmin(
  supabaseAdmin: ReturnType<typeof createClient>,
  userId: string,
): Promise<boolean> {
  const { data } = await supabaseAdmin
    .from("user_roles")
    .select("role")
    .eq("user_id", userId)
    .eq("role", "super_admin")
    .maybeSingle();
  return data?.role === "super_admin";
}

async function hasBusinessAccess(
  supabaseAdmin: ReturnType<typeof createClient>,
  userId: string,
  businessId: string,
): Promise<boolean> {
  if (!UUID_REGEX.test(businessId)) return false;

  const { data: biz } = await supabaseAdmin
    .from("businesses")
    .select("owner_user_id")
    .eq("id", businessId)
    .maybeSingle();
  if (biz && String(biz.owner_user_id) === userId) return true;

  const { data: staff } = await supabaseAdmin
    .from("team_members")
    .select("id")
    .eq("business_id", businessId)
    .eq("user_id", userId)
    .neq("status", "inactive")
    .limit(1);
  if (staff && staff.length > 0) return true;

  return await isSuperAdmin(supabaseAdmin, userId);
}

async function canDeleteObjectKey(
  supabaseAdmin: ReturnType<typeof createClient>,
  userId: string,
  objectKey: string,
  fullUrl: string,
  superAdmin: boolean,
): Promise<boolean> {
  if (superAdmin) return true;

  // 1. User-owned prefix: u/<uid>/... or legacy avatars/<uid>/... or qrcodes/<uid>/...
  if (
    objectKey.startsWith(`u/${userId}/`) ||
    objectKey.startsWith(`avatars/${userId}/`) ||
    objectKey.startsWith(`qrcodes/${userId}/`)
  ) {
    return true;
  }

  // 2. Business-owned prefix: b/<bizId>/...
  const bizPrefixMatch = objectKey.match(/^b\/([0-9a-f-]{36})\//i);
  if (bizPrefixMatch) {
    return await hasBusinessAccess(supabaseAdmin, userId, bizPrefixMatch[1]);
  }

  // 3. Legacy unprefixed objects: verify DB ownership before allowing delete
  const { data: selfUser } = await supabaseAdmin
    .from("users")
    .select("user_avatar_url")
    .eq("id", userId)
    .maybeSingle();
  if (selfUser?.user_avatar_url === fullUrl) return true;

  // Check businesses managed/owned by caller
  const { data: ownedBiz } = await supabaseAdmin
    .from("businesses")
    .select("id, business_logo_url, business_cover_url")
    .eq("owner_user_id", userId);
  const { data: staffBiz } = await supabaseAdmin
    .from("team_members")
    .select("business_id")
    .eq("user_id", userId)
    .neq("status", "inactive");

  const allowedBizIds = new Set<string>();
  for (const b of ownedBiz ?? []) {
    allowedBizIds.add(String(b.id));
    if (b.business_logo_url === fullUrl || b.business_cover_url === fullUrl) return true;
  }
  for (const s of staffBiz ?? []) {
    if (s.business_id) allowedBizIds.add(String(s.business_id));
  }

  if (allowedBizIds.size > 0) {
    const bizList = Array.from(allowedBizIds);
    const { data: prodHit } = await supabaseAdmin
      .from("business_products")
      .select("id")
      .in("business_id", bizList)
      .or(`image_url.eq.${fullUrl},video_url.eq.${fullUrl}`)
      .limit(1);
    if (prodHit && prodHit.length > 0) return true;

    const { data: feedHit } = await supabaseAdmin
      .from("feed_posts")
      .select("id")
      .in("business_id", bizList)
      .or(`media_url.eq.${fullUrl},thumbnail_url.eq.${fullUrl}`)
      .limit(1);
    if (feedHit && feedHit.length > 0) return true;
  }

  // Legacy chat folder: chat/<conversationId>/...
  const chatMatch = objectKey.match(/^chat\/([0-9a-f-]{36})\//i);
  if (chatMatch) {
    const { data: msgHit } = await supabaseAdmin
      .from("messages")
      .select("id")
      .eq("conversation_id", chatMatch[1])
      .eq("sender_id", userId)
      .eq("image_url", fullUrl)
      .limit(1);
    if (msgHit && msgHit.length > 0) return true;
  }

  return false;
}

Deno.serve(async (req) => {
  const corsHeaders = buildCorsHeaders(req);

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
    const authHeader = req.headers.get("Authorization") ?? "";
    if (!/^Bearer\s+/i.test(authHeader)) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

    const supabase = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: authErr } = await supabase.auth.getUser();
    if (authErr || !user) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const supabaseAdmin = createClient(supabaseUrl, supabaseServiceKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const accountId = Deno.env.get("R2_ACCOUNT_ID") ?? "";
    const accessKeyId = Deno.env.get("R2_ACCESS_KEY_ID") ?? "";
    const secretAccessKey = Deno.env.get("R2_SECRET_ACCESS_KEY") ?? "";
    const bucket = Deno.env.get("R2_BUCKET_NAME") ?? "";
    const publicBaseUrl = (Deno.env.get("R2_PUBLIC_URL") ?? "").replace(/\/+$/, "");

    if (!accountId || !accessKeyId || !secretAccessKey || !bucket || !publicBaseUrl) {
      return new Response(JSON.stringify({ error: "Storage service not configured" }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    if (/\.r2\.cloudflarestorage\.com(\/|$)/i.test(publicBaseUrl)) {
      console.error(
        "[r2-presign] R2_PUBLIC_URL points to private S3 API endpoint (*.r2.cloudflarestorage.com); must use public r2.dev or custom domain.",
      );
      return new Response(
        JSON.stringify({ error: "Storage public URL misconfigured" }),
        {
          status: 500,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const body = await req.json();
    const action = (body?.action ?? "upload").toString().toLowerCase();

    // --- ACTION: DELETE (Strict Ownership Enforcement) ---
    if (action === "delete") {
      const rawUrls: string[] = [];
      if (typeof body?.url === "string") rawUrls.push(body.url);
      if (Array.isArray(body?.urls)) {
        for (const u of body.urls) {
          if (typeof u === "string") rawUrls.push(u);
        }
      }

      const entries: Array<{ url: string; key: string }> = [];
      const seen = new Set<string>();
      for (const u of rawUrls) {
        const key = extractObjectKeyFromUrl(u, publicBaseUrl);
        if (key && !seen.has(key)) {
          seen.add(key);
          entries.push({ url: u.trim().split("?")[0], key });
        }
        if (entries.length >= 30) break;
      }

      const superAdmin = await isSuperAdmin(supabaseAdmin, user.id);
      const unauthorized: string[] = [];
      const authorizedEntries: Array<{ url: string; key: string }> = [];

      for (const entry of entries) {
        const allowed = await canDeleteObjectKey(
          supabaseAdmin,
          user.id,
          entry.key,
          entry.url,
          superAdmin,
        );
        if (allowed) authorizedEntries.push(entry);
        else unauthorized.push(entry.key);
      }

      if (unauthorized.length > 0) {
        return new Response(
          JSON.stringify({
            error: "Forbidden: You do not own one or more requested objects",
            unauthorized_count: unauthorized.length,
          }),
          {
            status: 403,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }

      const deleted: string[] = [];
      const failed: string[] = [];

      for (const entry of authorizedEntries) {
        const ok = await deleteR2Object({
          accountId,
          bucket,
          accessKeyId,
          secretAccessKey,
          objectKey: entry.key,
        });
        if (ok) deleted.push(entry.key);
        else failed.push(entry.key);
      }

      return new Response(JSON.stringify({ deleted, failed }), {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // --- ACTION: UPLOAD ---
    const folder = sanitizeAndValidateFolder(String(body?.folder ?? "feed"));
    if (!folder) {
      return new Response(JSON.stringify({ error: "Invalid or disallowed upload folder" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const fileName = (body?.fileName ?? "upload.jpg").toString();
    const rawMime = (body?.mimeType ?? "image/jpeg").toString();
    const validated = validateMimeAndExt(fileName, rawMime);
    if (!validated) {
      return new Response(
        JSON.stringify({ error: "Unsupported or blocked file type" }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        },
      );
    }

    const requestedBizId = String(body?.businessId ?? body?.business_id ?? "").trim();
    let ownerPrefix = `u/${user.id}`;
    if (requestedBizId) {
      const okBiz = await hasBusinessAccess(supabaseAdmin, user.id, requestedBizId);
      if (!okBiz) {
        return new Response(
          JSON.stringify({ error: "Forbidden: Not authorized for this business" }),
          {
            status: 403,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          },
        );
      }
      ownerPrefix = `b/${requestedBizId}`;
    }

    const rand = crypto.randomUUID().replace(/-/g, "").slice(0, 12);
    const objectKey = `${ownerPrefix}/${folder}/${Date.now()}_${rand}.${validated.ext}`;

    const uploadUrl = await createPresignedPutUrl({
      accountId,
      bucket,
      accessKeyId,
      secretAccessKey,
      objectKey,
      contentType: validated.mimeType,
      expiresSeconds: 300,
    });

    const publicUrl = `${publicBaseUrl}/${objectKey}`;
    return new Response(
      JSON.stringify({
        uploadUrl,
        publicUrl,
        objectKey,
        contentType: validated.mimeType,
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      },
    );
  } catch (err) {
    console.error("[r2-presign] Internal error:", err);
    return new Response(JSON.stringify({ error: "Internal server error" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
