import { serve } from "https://deno.land/std@0.177.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.6";
import { initializeApp, cert } from "npm:firebase-admin/app";
import { getMessaging } from "npm:firebase-admin/messaging";

/**
 * NGAM PUSH NOTIFICATION EDGE FUNCTION (`send-notification`)
 * ---------------------------------------------------------------------------
 * Triggered exclusively by Supabase Database Webhooks (`x-webhook-secret`).
 * Fails CLOSED when `NOTIFICATION_WEBHOOK_SECRET` is missing or mismatched.
 *
 * Supported tables:
 *  - `bookings`    : Stay / Service booking alerts (merchant & customer)
 *  - `orders`      : Paid orders & fulfillment status updates
 *  - `messages`    : Customer-merchant chat messages
 *  - `status_logs` : Legacy task / gig updates
 */

const firebaseServiceAccountRaw = Deno.env.get("FIREBASE_SERVICE_ACCOUNT") || "";
let firebaseReady = false;

if (firebaseServiceAccountRaw.trim().startsWith("{")) {
  try {
    const firebaseServiceAccount = JSON.parse(firebaseServiceAccountRaw);
    if (firebaseServiceAccount?.project_id && firebaseServiceAccount?.private_key) {
      initializeApp({
        credential: cert(firebaseServiceAccount),
      });
      firebaseReady = true;
    }
  } catch (e) {
    // Already initialized on warm isolate or malformed JSON
    const msg = e instanceof Error ? e.message : String(e);
    if (msg.includes("already exists")) {
      firebaseReady = true;
    } else {
      console.error("[send-notification] Firebase Admin init error:", msg);
    }
  }
}

const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
const supabaseKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
const supabase = createClient(supabaseUrl, supabaseKey);
const notificationSecret = (Deno.env.get("NOTIFICATION_WEBHOOK_SECRET") || "").trim();

function timingSafeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

serve(async (req: Request) => {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Method not allowed" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  try {
    // Fail-CLOSED authentication: never allow unauthenticated callers to trigger pushes.
    if (!notificationSecret) {
      console.error("[send-notification] NOTIFICATION_WEBHOOK_SECRET is not configured — rejecting request.");
      return new Response(
        JSON.stringify({ error: "Notification webhook secret not configured" }),
        { status: 503, headers: { "Content-Type": "application/json" } }
      );
    }

    const provided = (req.headers.get("x-webhook-secret") || "").trim();
    if (!provided || !timingSafeEqual(provided, notificationSecret)) {
      return new Response(JSON.stringify({ error: "Unauthorized" }), {
        status: 401,
        headers: { "Content-Type": "application/json" },
      });
    }

    const payload = await req.json();
    const table = String(payload?.table || "");
    const eventType = String(payload?.type || "").toUpperCase();
    const record = (payload?.record || {}) as Record<string, unknown>;
    const oldRecord = (payload?.old_record || {}) as Record<string, unknown>;

    let targetUserId: string | null = null;
    let title = "Ngam";
    let body = "Anda mempunyai kemas kini baharu.";
    let payloadData: Record<string, string> = {};

    // =========================================================================
    // 1. STAY & SERVICE BOOKINGS (`bookings`)
    // =========================================================================
    if (table === "bookings") {
      const bookingId = String(record.id || "");
      const businessId = String(record.business_id || "");
      const customerId = record.customer_id ? String(record.customer_id) : null;
      const serviceName = String(record.service_name || "Tempahan");
      const customerName = String(record.customer_name || "Pelanggan");
      const bookingDate = String(record.booking_date || "");
      const status = String(record.status || "").toLowerCase();
      const oldStatus = String(oldRecord.status || "").toLowerCase();

      // New confirmed/pending booking -> notify merchant owner
      if (
        (eventType === "INSERT" && (status === "pending" || status === "confirmed")) ||
        (eventType === "UPDATE" && oldStatus === "holding" && (status === "pending" || status === "confirmed"))
      ) {
        const { data: biz } = await supabase
          .from("businesses")
          .select("owner_user_id, business_name")
          .eq("id", businessId)
          .maybeSingle();

        if (biz?.owner_user_id) {
          targetUserId = String(biz.owner_user_id);
          title = `Tempahan Baharu • ${serviceName}`;
          body = `${customerName} telah membuat tempahan untuk ${bookingDate}.`;
          payloadData = {
            type: "booking_new",
            booking_id: bookingId,
            business_id: businessId,
          };
        }
      } else if (eventType === "UPDATE" && status && status !== oldStatus && customerId) {
        // Status updated by merchant -> notify customer
        const { data: biz } = await supabase
          .from("businesses")
          .select("business_name")
          .eq("id", businessId)
          .maybeSingle();
        const bizName = String(biz?.business_name || "Penginapan / Kedai");

        if (status === "confirmed") {
          targetUserId = customerId;
          title = `Tempahan Disahkan • ${bizName}`;
          body = `Tempahan ${serviceName} (${bookingDate}) anda telah disahkan.`;
          payloadData = { type: "booking_update", booking_id: bookingId, status };
        } else if (status === "in_progress") {
          targetUserId = customerId;
          title = `Daftar Masuk Aktif • ${bizName}`;
          body = `Selamat menginap! Daftar masuk untuk ${serviceName} telah direkodkan.`;
          payloadData = { type: "booking_update", booking_id: bookingId, status };
        } else if (status === "completed") {
          targetUserId = customerId;
          title = `Tempahan Selesai • ${bizName}`;
          body = `Terima kasih! Tempahan ${serviceName} telah selesai.`;
          payloadData = { type: "booking_update", booking_id: bookingId, status };
        } else if (status === "cancelled") {
          targetUserId = customerId;
          title = `Tempahan Dibatalkan • ${bizName}`;
          body = `Tempahan ${serviceName} (${bookingDate}) telah dibatalkan.`;
          payloadData = { type: "booking_update", booking_id: bookingId, status };
        }
      }
    }

    // =========================================================================
    // 2. ORDERS (`orders`)
    // =========================================================================
    if (!targetUserId && table === "orders") {
      const orderId = String(record.id || "");
      const ownerUserId = record.owner_user_id ? String(record.owner_user_id) : null;
      const customerId = record.customer_id ? String(record.customer_id) : null;
      const status = String(record.status || "").toLowerCase();
      const oldStatus = String(oldRecord.status || "").toLowerCase();
      const payStatus = String(record.payment_status || "").toLowerCase();
      const oldPayStatus = String(oldRecord.payment_status || "").toLowerCase();
      const customerName = String(record.customer_name || "Pelanggan");

      if (
        ownerUserId &&
        ((eventType === "INSERT" && (payStatus === "paid" || record.source === "online")) ||
          (eventType === "UPDATE" && payStatus === "paid" && oldPayStatus !== "paid"))
      ) {
        targetUserId = ownerUserId;
        title = "Pesanan Baharu Masuk";
        body = `Pesanan baharu daripada ${customerName} sedia diproses.`;
        payloadData = { type: "order_new", order_id: orderId };
      } else if (eventType === "UPDATE" && status && status !== oldStatus && customerId) {
        if (status === "completed" || status === "ready" || status === "cancelled") {
          targetUserId = customerId;
          title = status === "cancelled" ? "Pesanan Dibatalkan" : "Kemas Kini Pesanan";
          body =
            status === "ready"
              ? "Pesanan anda sudah sedia untuk diambil."
              : status === "completed"
                ? "Pesanan anda telah selesai. Terima kasih!"
                : "Pesanan anda telah dibatalkan.";
          payloadData = { type: "order_update", order_id: orderId, status };
        }
      }
    }

    // =========================================================================
    // 3. LEGACY GIG / TASK STATUS UPDATES (`status_logs`)
    // =========================================================================
    if (!targetUserId && table === "status_logs" && eventType === "INSERT") {
      const gigId = String(record.gig_id || "");
      const status = String(record.status || "");

      const { data: gig } = await supabase
        .from("gigs")
        .select("customer_id, gig_worker_id, title")
        .eq("id", gigId)
        .maybeSingle();

      if (gig) {
        if (status === "LOCKED" || status === "IN_PROGRESS" || status === "COMPLETED") {
          targetUserId = gig.customer_id ? String(gig.customer_id) : null;
          title = `Kemas Kini Tugasan: ${gig.title}`;
          body = `Status tugasan anda kini: ${status}`;
          payloadData = { type: "gig_update", gig_id: gigId };
        } else if (status === "CANCELLED") {
          targetUserId = gig.gig_worker_id ? String(gig.gig_worker_id) : null;
          title = "Tugasan Dibatalkan";
          body = `Tugasan '${gig.title}' telah dibatalkan.`;
          payloadData = { type: "gig_update", gig_id: gigId };
        }
      }
    }

    // =========================================================================
    // 4. CHAT MESSAGES (`messages`)
    // =========================================================================
    if (!targetUserId && table === "messages" && eventType === "INSERT") {
      const senderId = String(record.sender_id || "");
      const conversationId = String(record.conversation_id || "");
      const content = String(record.content || "");

      const { data: conv } = await supabase
        .from("conversations")
        .select("user1_id, user2_id")
        .eq("id", conversationId)
        .maybeSingle();

      if (conv) {
        targetUserId = conv.user1_id === senderId
          ? String(conv.user2_id)
          : String(conv.user1_id);

        // Fixed column name: public.users uses `user_name`
        const { data: sender } = await supabase
          .from("users")
          .select("user_name")
          .eq("id", senderId)
          .maybeSingle();

        const senderName = String(sender?.user_name || "Pengguna Ngam");

        const { data: recentMessages } = await supabase
          .from("messages")
          .select("content, image_url, sender_id")
          .eq("conversation_id", conversationId)
          .order("created_at", { ascending: false })
          .limit(4);

        let bodyText = content;
        if (recentMessages && recentMessages.length > 0) {
          const chronological = recentMessages.reverse();
          const lines = chronological
            .filter((msg: Record<string, unknown>) =>
              !String(msg.content || "").startsWith("__SYSTEM__Context:")
            )
            .map((msg: Record<string, unknown>) => {
              let txt = msg.image_url ? "📷 Foto" : String(msg.content || "");
              if (txt.startsWith("__SYSTEM__:")) {
                txt = txt.replace("__SYSTEM__:", "");
              } else if (txt.startsWith("__TASK_CARD__:")) {
                txt = "Menghantar Kad Tugasan";
              } else if (txt.startsWith("__QUOTE__:")) {
                txt = "Menghantar Sebut Harga";
              } else if (txt.startsWith("__COUNTER__:")) {
                txt = "Menghantar Tawaran Balas";
              } else if (txt === "__REQUEST_LOC__") {
                txt = "Meminta Lokasi Anda";
              }
              return msg.sender_id === senderId ? txt : `Anda: ${txt}`;
            });
          bodyText = lines.join("\n");
        }

        title = senderName;
        body = bodyText || "Mesej baharu";
        payloadData = { type: "chat_message", conversation_id: conversationId };
      }
    }

    // =========================================================================
    // 5. SEND PUSH NOTIFICATION VIA FCM
    // =========================================================================
    if (!targetUserId) {
      return new Response(JSON.stringify({ message: "No notification target for event" }), {
        headers: { "Content-Type": "application/json" },
        status: 200,
      });
    }

    if (!firebaseReady) {
      console.warn("[send-notification] FIREBASE_SERVICE_ACCOUNT not configured — skipping FCM send.");
      return new Response(
        JSON.stringify({ skipped: true, reason: "firebase_not_configured" }),
        { headers: { "Content-Type": "application/json" }, status: 200 }
      );
    }

    // Fixed column name: public.users stores FCM token in `user_fcm_token`
    const { data: user } = await supabase
      .from("users")
      .select("user_fcm_token")
      .eq("id", targetUserId)
      .maybeSingle();

    const fcmToken = user?.user_fcm_token ? String(user.user_fcm_token).trim() : "";
    if (!fcmToken) {
      return new Response(
        JSON.stringify({ skipped: true, reason: "no_fcm_token" }),
        { headers: { "Content-Type": "application/json" }, status: 200 }
      );
    }

    const message = {
      notification: { title, body },
      android: {
        notification: {
          tag:
            payloadData.booking_id ||
            payloadData.order_id ||
            payloadData.conversation_id ||
            payloadData.gig_id ||
            "ngam_update",
          sound: "default",
          defaultVibrateTimings: true,
          defaultSound: true,
          icon: "notification",
        },
      },
      data: payloadData,
      token: fcmToken,
    };

    const response = await getMessaging().send(message);
    return new Response(JSON.stringify({ success: true, response }), {
      headers: { "Content-Type": "application/json" },
      status: 200,
    });
  } catch (error) {
    console.error("[send-notification] Error processing webhook:", error);
    const errorMessage = error instanceof Error ? error.message : String(error);
    return new Response(JSON.stringify({ error: errorMessage }), {
      headers: { "Content-Type": "application/json" },
      status: 500,
    });
  }
});
