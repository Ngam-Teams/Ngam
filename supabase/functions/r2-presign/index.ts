// =============================================================================
// Supabase Edge Function: r2-presign (Upload Presigned PUT + Authenticated DELETE)
// Zero external dependencies — uses native Web Crypto API (AWS SigV4).
// Required Secrets:
//   R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY,
//   R2_BUCKET_NAME, R2_PUBLIC_URL
// =============================================================================

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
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
    .map((seg) => encodeURIComponent(seg).replace(/[!'()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase()))
    .join("/");
}

async function createPresignedPutUrl(opts: {
  accountId: string;
  bucket: string;
  accessKeyId: string;
  secretAccessKey: string;
  objectKey: string;
  expiresSeconds?: number;
}): Promise<string> {
  const now = new Date();
  const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const dateStamp = amzDate.slice(0, 8);
  const host = `${opts.accountId}.r2.cloudflarestorage.com`;
  const canonicalUri = `/${encodeRfc3986Path(opts.bucket)}/${encodeRfc3986Path(opts.objectKey)}`;
  const credentialScope = `${dateStamp}/auto/s3/aws4_request`;
  const expires = String(opts.expiresSeconds ?? 300);

  const queryParams = new URLSearchParams({
    "X-Amz-Algorithm": "AWS4-HMAC-SHA256",
    "X-Amz-Credential": `${opts.accessKeyId}/${credentialScope}`,
    "X-Amz-Date": amzDate,
    "X-Amz-Expires": expires,
    "X-Amz-SignedHeaders": "host",
  });
  queryParams.sort();
  const canonicalQuery = queryParams.toString();

  const canonicalHeaders = `host:${host}\n`;
  const canonicalRequest = [
    "PUT",
    canonicalUri,
    canonicalQuery,
    canonicalHeaders,
    "host",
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

  // R2/S3 returns 204 No Content (or 200 / 404 if already deleted)
  return resp.status === 204 || resp.status === 200 || resp.status === 404;
}

function sanitizeFolder(raw: string): string {
  const cleaned = (raw || "feed").replace(/[^a-zA-Z0-9/_-]/g, "").replace(/^\/+|\/+$/g, "");
  if (!cleaned || cleaned.includes("..")) return "feed";
  return cleaned;
}

function inferExt(fileName: string, mimeType: string): string {
  const parts = (fileName || "").split(".");
  if (parts.length > 1) {
    const ext = parts.pop()!.toLowerCase().replace(/[^a-z0-9]/g, "");
    if (ext.length >= 2 && ext.length <= 5) return ext;
  }
  if ((mimeType || "").includes("video")) return "mp4";
  if ((mimeType || "").includes("audio")) return "mp3";
  if ((mimeType || "").includes("png")) return "png";
  if ((mimeType || "").includes("webp")) return "webp";
  if ((mimeType || "").includes("pdf")) return "pdf";
  return "jpg";
}

function extractObjectKeyFromUrl(url: string, publicBaseUrl: string): string | null {
  const cleanUrl = (url || "").trim().split("?")[0];
  const base = publicBaseUrl.replace(/\/+$/, "");
  if (!cleanUrl || !base || !cleanUrl.startsWith(base + "/")) return null;
  const key = decodeURIComponent(cleanUrl.slice(base.length + 1)).replace(/^\/+/, "");
  if (!key || key.includes("..")) return null;
  return key;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get("Authorization") ?? "";
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";

    // Require authenticated Supabase user for both upload & delete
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

    const accountId = Deno.env.get("R2_ACCOUNT_ID") ?? "";
    const accessKeyId = Deno.env.get("R2_ACCESS_KEY_ID") ?? "";
    const secretAccessKey = Deno.env.get("R2_SECRET_ACCESS_KEY") ?? "";
    const bucket = Deno.env.get("R2_BUCKET_NAME") ?? "";
    const publicBaseUrl = (Deno.env.get("R2_PUBLIC_URL") ?? "").replace(/\/+$/, "");

    if (!accountId || !accessKeyId || !secretAccessKey || !bucket || !publicBaseUrl) {
      return new Response(JSON.stringify({ error: "R2 secrets not configured" }), {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const body = await req.json();
    const action = (body?.action ?? "upload").toString().toLowerCase();

    // --- ACTION: DELETE ---
    if (action === "delete") {
      const rawUrls: string[] = [];
      if (typeof body?.url === "string") rawUrls.push(body.url);
      if (Array.isArray(body?.urls)) {
        for (const u of body.urls) {
          if (typeof u === "string") rawUrls.push(u);
        }
      }

      const uniqueKeys = Array.from(
        new Set(
          rawUrls
            .map((u) => extractObjectKeyFromUrl(u, publicBaseUrl))
            .filter((k): k is string => Boolean(k)),
        ),
      ).slice(0, 30);

      const deleted: string[] = [];
      const failed: string[] = [];

      for (const key of uniqueKeys) {
        const ok = await deleteR2Object({
          accountId,
          bucket,
          accessKeyId,
          secretAccessKey,
          objectKey: key,
        });
        if (ok) deleted.push(key);
        else failed.push(key);
      }

      return new Response(JSON.stringify({ deleted, failed }), {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // --- ACTION: UPLOAD (default, 100% backwards-compatible) ---
    const folder = sanitizeFolder(body?.folder ?? "feed");
    const fileName = (body?.fileName ?? "upload.jpg").toString();
    const mimeType = (body?.mimeType ?? "image/jpeg").toString();
    const ext = inferExt(fileName, mimeType);
    const rand = crypto.randomUUID().replace(/-/g, "").slice(0, 10);
    const objectKey = `${folder}/${Date.now()}_${rand}.${ext}`;

    const uploadUrl = await createPresignedPutUrl({
      accountId,
      bucket,
      accessKeyId,
      secretAccessKey,
      objectKey,
      expiresSeconds: 300,
    });

    const publicUrl = `${publicBaseUrl}/${objectKey}`;
    return new Response(JSON.stringify({ uploadUrl, publicUrl, objectKey }), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err) {
    return new Response(JSON.stringify({ error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
