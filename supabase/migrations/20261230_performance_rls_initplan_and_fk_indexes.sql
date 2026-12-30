-- ==============================================================================
-- PERFORMANCE: RLS INITPLAN OPTIMIZATION, FK COVERING INDEXES & DUPLICATE CLEANUP
-- Tarikh : 2026-12-30
-- Fail   : 20261230_performance_rls_initplan_and_fk_indexes.sql
-- ==============================================================================
-- Zero-downtime optimization:
--   1. Buang indeks duplikat pada public.reviews.
--   2. Tambah indeks FK meliputi bagi 48 foreign key tanpa indeks.
--   3. Kemas kini in-place (ALTER POLICY) polisi RLS supaya auth.*() &
--      current_setting() dinilai sekali sahaja setiap pertanyaan (InitPlan).

-- 1. Buang indeks duplikat public.reviews (simpan idx_reviews_business_created)
DROP INDEX IF EXISTS public.idx_reviews_business_id;

-- 2. Tambah indeks untuk semua Foreign Key tanpa indeks meliputi
CREATE INDEX IF NOT EXISTS "idx_audit_logs_actor_user_id_fk" ON public."audit_logs" ("actor_user_id");
CREATE INDEX IF NOT EXISTS "idx_bookings_staff_id_fk" ON public."bookings" ("staff_id");
CREATE INDEX IF NOT EXISTS "idx_business_announcements_author_id_fk" ON public."business_announcements" ("author_id");
CREATE INDEX IF NOT EXISTS "idx_business_announcements_business_id_fk" ON public."business_announcements" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_business_platform_transactions_booking_id_fk" ON public."business_platform_transactions" ("booking_id");
CREATE INDEX IF NOT EXISTS "idx_business_platform_transactions_business_id_fk" ON public."business_platform_transactions" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_business_platform_transactions_customer_id_fk" ON public."business_platform_transactions" ("customer_id");
CREATE INDEX IF NOT EXISTS "idx_business_platform_transactions_order_id_fk" ON public."business_platform_transactions" ("order_id");
CREATE INDEX IF NOT EXISTS "idx_business_products_shop_id_fk" ON public."business_products" ("shop_id");
CREATE INDEX IF NOT EXISTS "idx_cash_drawer_shifts_cashier_user_id_fk" ON public."cash_drawer_shifts" ("cashier_user_id");
CREATE INDEX IF NOT EXISTS "idx_client_error_logs_user_id_fk" ON public."client_error_logs" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_conversations_last_message_sender_id_fk" ON public."conversations" ("last_message_sender_id");
CREATE INDEX IF NOT EXISTS "idx_conversations_user2_id_fk" ON public."conversations" ("user2_id");
CREATE INDEX IF NOT EXISTS "idx_customer_loyalty_cards_business_id_fk" ON public."customer_loyalty_cards" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_customer_loyalty_cards_program_id_fk" ON public."customer_loyalty_cards" ("program_id");
CREATE INDEX IF NOT EXISTS "idx_customer_loyalty_cards_user_id_fk" ON public."customer_loyalty_cards" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_disputes_conversation_id_fk" ON public."disputes" ("conversation_id");
CREATE INDEX IF NOT EXISTS "idx_feed_music_tracks_created_by_fk" ON public."feed_music_tracks" ("created_by");
CREATE INDEX IF NOT EXISTS "idx_feed_post_reports_reporter_id_fk" ON public."feed_post_reports" ("reporter_id");
CREATE INDEX IF NOT EXISTS "idx_loyalty_programs_business_id_fk" ON public."loyalty_programs" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_messages_conversation_id_fk" ON public."messages" ("conversation_id");
CREATE INDEX IF NOT EXISTS "idx_messages_sender_id_fk" ON public."messages" ("sender_id");
CREATE INDEX IF NOT EXISTS "idx_notifications_business_id_fk" ON public."notifications" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_notifications_user_id_fk" ON public."notifications" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_order_items_order_id_fk" ON public."order_items" ("order_id");
CREATE INDEX IF NOT EXISTS "idx_order_items_product_id_fk" ON public."order_items" ("product_id");
CREATE INDEX IF NOT EXISTS "idx_orders_owner_user_id_fk" ON public."orders" ("owner_user_id");
CREATE INDEX IF NOT EXISTS "idx_payment_methods_user_id_fk" ON public."payment_methods" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_payout_requests_admin_reviewer_id_fk" ON public."payout_requests" ("admin_reviewer_id");
CREATE INDEX IF NOT EXISTS "idx_payout_requests_requested_by_user_id_fk" ON public."payout_requests" ("requested_by_user_id");
CREATE INDEX IF NOT EXISTS "idx_platform_settings_updated_by_fk" ON public."platform_settings" ("updated_by");
CREATE INDEX IF NOT EXISTS "idx_queue_tickets_assigned_staff_id_fk" ON public."queue_tickets" ("assigned_staff_id");
CREATE INDEX IF NOT EXISTS "idx_queue_tickets_business_id_fk" ON public."queue_tickets" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_queue_tickets_service_id_fk" ON public."queue_tickets" ("service_id");
CREATE INDEX IF NOT EXISTS "idx_reviews_merchant_reply_by_fk" ON public."reviews" ("merchant_reply_by");
CREATE INDEX IF NOT EXISTS "idx_staff_attendance_user_id_fk" ON public."staff_attendance" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_staff_leaves_approved_by_fk" ON public."staff_leaves" ("approved_by");
CREATE INDEX IF NOT EXISTS "idx_staff_leaves_business_id_fk" ON public."staff_leaves" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_staff_leaves_user_id_fk" ON public."staff_leaves" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_staff_payroll_settings_staff_id_fk" ON public."staff_payroll_settings" ("staff_id");
CREATE INDEX IF NOT EXISTS "idx_staff_payslips_payroll_id_fk" ON public."staff_payslips" ("payroll_id");
CREATE INDEX IF NOT EXISTS "idx_support_tickets_replied_by_fk" ON public."support_tickets" ("replied_by");
CREATE INDEX IF NOT EXISTS "idx_team_members_business_id_fk" ON public."team_members" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_team_members_user_id_fk" ON public."team_members" ("user_id");
CREATE INDEX IF NOT EXISTS "idx_transactions_business_id_fk" ON public."transactions" ("business_id");
CREATE INDEX IF NOT EXISTS "idx_transactions_customer_id_fk" ON public."transactions" ("customer_id");
CREATE INDEX IF NOT EXISTS "idx_voucher_usages_order_id_fk" ON public."voucher_usages" ("order_id");
CREATE INDEX IF NOT EXISTS "idx_wallet_transactions_user_id_fk" ON public."wallet_transactions" ("user_id");

-- 3. Optimumkan polisi RLS (InitPlan: (select auth.*()) & (select current_setting(...)))
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'audit_logs' AND policyname = 'Audit logs insert policy') THEN
    EXECUTE $pol$ALTER POLICY "Audit logs insert policy" ON public."audit_logs" WITH CHECK (((actor_user_id = (select auth.uid())) AND ((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = audit_logs.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = audit_logs.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'audit_logs' AND policyname = 'Audit logs select policy') THEN
    EXECUTE $pol$ALTER POLICY "Audit logs select policy" ON public."audit_logs" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = audit_logs.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = audit_logs.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.role = ANY (ARRAY['tenant_admin'::text, 'manager'::text])) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'bookings' AND policyname = 'Customers read own bookings') THEN
    EXECUTE $pol$ALTER POLICY "Customers read own bookings" ON public."bookings" USING (((customer_id = (select auth.uid())) OR ((booking_metadata ->> 'customer_auth_id'::text) = ((select auth.uid()))::text)));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'bookings' AND policyname = 'Users can delete own holds') THEN
    EXECUTE $pol$ALTER POLICY "Users can delete own holds" ON public."bookings" USING (((customer_id = (select auth.uid())) AND ((status)::text = 'holding'::text) AND (lower(COALESCE((booking_metadata ->> 'payment_status'::text), ''::text)) <> 'paid'::text)));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'bookings' AND policyname = 'Users can insert booking hold') THEN
    EXECUTE $pol$ALTER POLICY "Users can insert booking hold" ON public."bookings" WITH CHECK (((customer_id = (select auth.uid())) AND ((status)::text = ANY ((ARRAY['holding'::character varying, 'pending'::character varying])::text[]))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'bookings' AND policyname = 'Users can update own booking') THEN
    EXECUTE $pol$ALTER POLICY "Users can update own booking" ON public."bookings" USING ((((customer_id = (select auth.uid())) OR ((booking_metadata ->> 'customer_auth_id'::text) = ((select auth.uid()))::text)) AND ((status)::text = ANY ((ARRAY['holding'::character varying, 'pending'::character varying])::text[])))) WITH CHECK ((((customer_id = (select auth.uid())) OR ((booking_metadata ->> 'customer_auth_id'::text) = ((select auth.uid()))::text)) AND ((status)::text = ANY ((ARRAY['holding'::character varying, 'pending'::character varying, 'cancelled'::character varying])::text[]))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'business_integrations' AND policyname = 'Business integrations owner and staff write') THEN
    EXECUTE $pol$ALTER POLICY "Business integrations owner and staff write" ON public."business_integrations" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = business_integrations.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(business_id, ARRAY['tenant_admin'::text, 'manager'::text]) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))))) WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = business_integrations.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(business_id, ARRAY['tenant_admin'::text, 'manager'::text]) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'business_kyc' AND policyname = 'kyc owner insert') THEN
    EXECUTE $pol$ALTER POLICY "kyc owner insert" ON public."business_kyc" WITH CHECK (((owner_user_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = business_kyc.business_id) AND (b.owner_user_id = (select auth.uid())))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'business_kyc' AND policyname = 'kyc owner select') THEN
    EXECUTE $pol$ALTER POLICY "kyc owner select" ON public."business_kyc" USING ((owner_user_id = (select auth.uid())));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'business_kyc' AND policyname = 'kyc owner update') THEN
    EXECUTE $pol$ALTER POLICY "kyc owner update" ON public."business_kyc" USING (((owner_user_id = (select auth.uid())) AND (status = ANY (ARRAY['pending'::text, 'rejected'::text])))) WITH CHECK ((owner_user_id = (select auth.uid())));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'client_error_logs' AND policyname = 'Super admins can delete client error logs') THEN
    EXECUTE $pol$ALTER POLICY "Super admins can delete client error logs" ON public."client_error_logs" USING (((EXISTS ( SELECT 1
   FROM users u
  WHERE ((u.id = (select auth.uid())) AND ((u.role)::text = 'admin'::text)))) OR (COALESCE((((select auth.jwt()) -> 'app_metadata'::text) ->> 'role'::text), ''::text) = ANY (ARRAY['admin'::text, 'super_admin'::text]))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'client_error_logs' AND policyname = 'Super admins can view client error logs') THEN
    EXECUTE $pol$ALTER POLICY "Super admins can view client error logs" ON public."client_error_logs" USING (((EXISTS ( SELECT 1
   FROM users u
  WHERE ((u.id = (select auth.uid())) AND ((u.role)::text = 'admin'::text)))) OR (COALESCE((((select auth.jwt()) -> 'app_metadata'::text) ->> 'role'::text), ''::text) = ANY (ARRAY['admin'::text, 'super_admin'::text]))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'conversations' AND policyname = 'Users insert own conversations') THEN
    EXECUTE $pol$ALTER POLICY "Users insert own conversations" ON public."conversations" WITH CHECK ((((select auth.uid()) = user1_id) OR ((select auth.uid()) = user2_id)));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'dispute_messages' AND policyname = 'Dispute messages participant & admin select') THEN
    EXECUTE $pol$ALTER POLICY "Dispute messages participant & admin select" ON public."dispute_messages" USING ((EXISTS ( SELECT 1
   FROM disputes d
  WHERE ((d.id = dispute_messages.dispute_id) AND ((d.customer_id = (select auth.uid())) OR is_active_staff_of(d.business_id) OR (EXISTS ( SELECT 1
           FROM businesses b
          WHERE ((b.id = d.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_super_admin())))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'dispute_messages' AND policyname = 'Dispute messages participant insert') THEN
    EXECUTE $pol$ALTER POLICY "Dispute messages participant insert" ON public."dispute_messages" WITH CHECK ((((sender_id IS NULL) OR (sender_id = (select auth.uid()))) AND (EXISTS ( SELECT 1
   FROM disputes d
  WHERE ((d.id = dispute_messages.dispute_id) AND (((d.customer_id = (select auth.uid())) AND (dispute_messages.sender_role = 'customer'::text)) OR ((is_active_staff_of(d.business_id) OR (EXISTS ( SELECT 1
           FROM businesses b
          WHERE ((b.id = d.business_id) AND (b.owner_user_id = (select auth.uid())))))) AND (dispute_messages.sender_role = 'business'::text)) OR (is_super_admin() AND (dispute_messages.sender_role = ANY (ARRAY['moderator'::text, 'system'::text])))))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'disputes' AND policyname = 'Business staff update dispute') THEN
    EXECUTE $pol$ALTER POLICY "Business staff update dispute" ON public."disputes" USING ((is_active_staff_of(business_id) OR (EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = disputes.business_id) AND (b.owner_user_id = (select auth.uid()))))))) WITH CHECK ((is_active_staff_of(business_id) OR (EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = disputes.business_id) AND (b.owner_user_id = (select auth.uid())))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'disputes' AND policyname = 'Customer insert own dispute') THEN
    EXECUTE $pol$ALTER POLICY "Customer insert own dispute" ON public."disputes" WITH CHECK ((customer_id = (select auth.uid())));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'disputes' AND policyname = 'Customer withdraw own dispute') THEN
    EXECUTE $pol$ALTER POLICY "Customer withdraw own dispute" ON public."disputes" USING ((customer_id = (select auth.uid()))) WITH CHECK ((customer_id = (select auth.uid())));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'disputes' AND policyname = 'Disputes participant & admin select') THEN
    EXECUTE $pol$ALTER POLICY "Disputes participant & admin select" ON public."disputes" USING (((customer_id = (select auth.uid())) OR is_active_staff_of(business_id) OR (EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = disputes.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_super_admin()));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_comment_likes' AND policyname = 'Users manage own feed comment likes') THEN
    EXECUTE $pol$ALTER POLICY "Users manage own feed comment likes" ON public."feed_comment_likes" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_music_tracks' AND policyname = 'Admins can manage feed music tracks') THEN
    EXECUTE $pol$ALTER POLICY "Admins can manage feed music tracks" ON public."feed_music_tracks" USING ((EXISTS ( SELECT 1
   FROM users u
  WHERE ((u.id = (select auth.uid())) AND (lower((COALESCE(u.role, ''::character varying))::text) = ANY (ARRAY['admin'::text, 'super_admin'::text, 'superadmin'::text])))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM users u
  WHERE ((u.id = (select auth.uid())) AND (lower((COALESCE(u.role, ''::character varying))::text) = ANY (ARRAY['admin'::text, 'super_admin'::text, 'superadmin'::text]))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_post_likes' AND policyname = 'Users manage own feed post likes') THEN
    EXECUTE $pol$ALTER POLICY "Users manage own feed post likes" ON public."feed_post_likes" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_post_saves' AND policyname = 'Users manage own feed post saves') THEN
    EXECUTE $pol$ALTER POLICY "Users manage own feed post saves" ON public."feed_post_saves" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_post_shares' AND policyname = 'Users manage own feed post shares') THEN
    EXECUTE $pol$ALTER POLICY "Users manage own feed post shares" ON public."feed_post_shares" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_posts' AND policyname = 'Feed posts delete policy') THEN
    EXECUTE $pol$ALTER POLICY "Feed posts delete policy" ON public."feed_posts" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = feed_posts.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = feed_posts.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.role = ANY (ARRAY['tenant_admin'::text, 'manager'::text])) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_posts' AND policyname = 'Feed posts insert policy') THEN
    EXECUTE $pol$ALTER POLICY "Feed posts insert policy" ON public."feed_posts" WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = feed_posts.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = feed_posts.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'feed_posts' AND policyname = 'Feed posts update policy') THEN
    EXECUTE $pol$ALTER POLICY "Feed posts update policy" ON public."feed_posts" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = feed_posts.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = feed_posts.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))))) WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = feed_posts.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = feed_posts.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'messages' AND policyname = 'Business staff can insert business messages') THEN
    EXECUTE $pol$ALTER POLICY "Business staff can insert business messages" ON public."messages" WITH CHECK (((sender_id = (select auth.uid())) AND (EXISTS ( SELECT 1
   FROM conversations c
  WHERE ((c.id = messages.conversation_id) AND (c.business_id IS NOT NULL) AND is_active_staff_of(c.business_id))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'messages' AND policyname = 'Participants and business staff can update messages read state') THEN
    EXECUTE $pol$ALTER POLICY "Participants and business staff can update messages read state" ON public."messages" USING ((EXISTS ( SELECT 1
   FROM conversations c
  WHERE ((c.id = messages.conversation_id) AND ((c.user1_id = (select auth.uid())) OR (c.user2_id = (select auth.uid())) OR ((c.business_id IS NOT NULL) AND is_active_staff_of(c.business_id))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM conversations c
  WHERE ((c.id = messages.conversation_id) AND ((c.user1_id = (select auth.uid())) OR (c.user2_id = (select auth.uid())) OR ((c.business_id IS NOT NULL) AND is_active_staff_of(c.business_id)))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'messages' AND policyname = 'Users insert messages in own conversations') THEN
    EXECUTE $pol$ALTER POLICY "Users insert messages in own conversations" ON public."messages" WITH CHECK ((((select auth.uid()) = sender_id) AND (EXISTS ( SELECT 1
   FROM conversations c
  WHERE ((c.id = messages.conversation_id) AND ((c.user1_id = (select auth.uid())) OR (c.user2_id = (select auth.uid()))))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'order_shipments' AND policyname = 'Order shipments read policy') THEN
    EXECUTE $pol$ALTER POLICY "Order shipments read policy" ON public."order_shipments" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = order_shipments.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(business_id, ARRAY['tenant_admin'::text, 'manager'::text, 'staff'::text]) OR (EXISTS ( SELECT 1
   FROM orders o
  WHERE ((o.id = order_shipments.order_id) AND ((o.customer_id = (select auth.uid())) OR (o.owner_user_id = (select auth.uid())))))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'order_shipments' AND policyname = 'Order shipments write policy') THEN
    EXECUTE $pol$ALTER POLICY "Order shipments write policy" ON public."order_shipments" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = order_shipments.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(business_id, ARRAY['tenant_admin'::text, 'manager'::text, 'staff'::text]) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))))) WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = order_shipments.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(business_id, ARRAY['tenant_admin'::text, 'manager'::text, 'staff'::text]) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'platform_integrations' AND policyname = 'Platform integrations super admin only') THEN
    EXECUTE $pol$ALTER POLICY "Platform integrations super admin only" ON public."platform_integrations" USING ((EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'reviews' AND policyname = 'Users can delete own reviews') THEN
    EXECUTE $pol$ALTER POLICY "Users can delete own reviews" ON public."reviews" USING (((user_id = (select auth.uid())) OR (EXISTS ( SELECT 1
   FROM users u
  WHERE ((u.id = (select auth.uid())) AND ((u.role)::text = 'admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'saved_feed_music' AND policyname = 'Users manage own saved feed music') THEN
    EXECUTE $pol$ALTER POLICY "Users manage own saved feed music" ON public."saved_feed_music" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'staff_payroll_settings' AND policyname = 'payroll_settings_staff_select_own') THEN
    EXECUTE $pol$ALTER POLICY "payroll_settings_staff_select_own" ON public."staff_payroll_settings" USING ((EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.id = staff_payroll_settings.staff_id) AND (tm.user_id = (select auth.uid())) AND (tm.status <> 'inactive'::text)))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'staff_payslips' AND policyname = 'staff_payslips_staff_select_own_published') THEN
    EXECUTE $pol$ALTER POLICY "staff_payslips_staff_select_own_published" ON public."staff_payslips" USING (((status = ANY (ARRAY['approved'::text, 'paid'::text])) AND ((user_id = (select auth.uid())) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.id = staff_payslips.staff_id) AND (tm.user_id = (select auth.uid())) AND (tm.status <> 'inactive'::text)))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'stay_room_secrets' AND policyname = 'stay secrets owner all') THEN
    EXECUTE $pol$ALTER POLICY "stay secrets owner all" ON public."stay_room_secrets" USING ((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = stay_room_secrets.business_id) AND (b.owner_user_id = (select auth.uid())))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = stay_room_secrets.business_id) AND (b.owner_user_id = (select auth.uid()))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'stay_room_secrets' AND policyname = 'stay_room_secrets_owner_manage') THEN
    EXECUTE $pol$ALTER POLICY "stay_room_secrets_owner_manage" ON public."stay_room_secrets" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = stay_room_secrets.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR ((to_regprocedure('public.is_business_manager(uuid)'::text) IS NOT NULL) AND is_business_manager(business_id)) OR ((to_regprocedure('public.is_super_admin()'::text) IS NOT NULL) AND is_super_admin()))) WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = stay_room_secrets.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR ((to_regprocedure('public.is_business_manager(uuid)'::text) IS NOT NULL) AND is_business_manager(business_id)) OR ((to_regprocedure('public.is_super_admin()'::text) IS NOT NULL) AND is_super_admin())));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'support_tickets' AND policyname = 'Authenticated users can submit support tickets') THEN
    EXECUTE $pol$ALTER POLICY "Authenticated users can submit support tickets" ON public."support_tickets" WITH CHECK (((user_id IS NULL) OR ((select auth.uid()) = user_id)));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'support_tickets' AND policyname = 'Super admins manage all support tickets') THEN
    EXECUTE $pol$ALTER POLICY "Super admins manage all support tickets" ON public."support_tickets" USING ((EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'support_tickets' AND policyname = 'Users can view own support tickets') THEN
    EXECUTE $pol$ALTER POLICY "Users can view own support tickets" ON public."support_tickets" USING ((((select auth.uid()) = user_id) OR ((business_id IS NOT NULL) AND ((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = support_tickets.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = support_tickets.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'team_members' AND policyname = 'Staff can update own details') THEN
    EXECUTE $pol$ALTER POLICY "Staff can update own details" ON public."team_members" USING (((status <> 'inactive'::text) AND ((user_id = ( SELECT auth.uid() AS uid)) OR ((user_id IS NULL) AND (lower(email) = lower(COALESCE(( SELECT ((select auth.jwt()) ->> 'email'::text)), ''::text))))))) WITH CHECK (((status <> 'inactive'::text) AND ((user_id = ( SELECT auth.uid() AS uid)) OR (lower(email) = lower(COALESCE(( SELECT ((select auth.jwt()) ->> 'email'::text)), ''::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'team_members' AND policyname = 'Team members read') THEN
    EXECUTE $pol$ALTER POLICY "Team members read" ON public."team_members" USING (((user_id = ( SELECT auth.uid() AS uid)) OR (lower(email) = lower(COALESCE(( SELECT ((select auth.jwt()) ->> 'email'::text)), ''::text))) OR is_business_owner_or_staff(business_id)));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_personalization_profiles' AND policyname = 'user_personalization_delete_own') THEN
    EXECUTE $pol$ALTER POLICY "user_personalization_delete_own" ON public."user_personalization_profiles" USING (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_personalization_profiles' AND policyname = 'user_personalization_insert_own') THEN
    EXECUTE $pol$ALTER POLICY "user_personalization_insert_own" ON public."user_personalization_profiles" WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_personalization_profiles' AND policyname = 'user_personalization_select_own') THEN
    EXECUTE $pol$ALTER POLICY "user_personalization_select_own" ON public."user_personalization_profiles" USING (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_personalization_profiles' AND policyname = 'user_personalization_update_own') THEN
    EXECUTE $pol$ALTER POLICY "user_personalization_update_own" ON public."user_personalization_profiles" USING (((select auth.uid()) = user_id)) WITH CHECK (((select auth.uid()) = user_id));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'user_roles' AND policyname = 'Users can view own roles') THEN
    EXECUTE $pol$ALTER POLICY "Users can view own roles" ON public."user_roles" USING (((user_id = (select auth.uid())) OR is_super_admin()));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'users' AND policyname = 'Users read own or business customers') THEN
    EXECUTE $pol$ALTER POLICY "Users read own or business customers" ON public."users" USING (((id = (select auth.uid())) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))) OR (EXISTS ( SELECT 1
   FROM orders o
  WHERE ((o.customer_id = users.id) AND ((o.owner_user_id = (select auth.uid())) OR (EXISTS ( SELECT 1
           FROM businesses b
          WHERE ((b.id = o.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(o.business_id))))) OR (EXISTS ( SELECT 1
   FROM bookings bk
  WHERE ((bk.customer_id = users.id) AND ((EXISTS ( SELECT 1
           FROM businesses b
          WHERE ((b.id = bk.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(bk.business_id))))) OR (EXISTS ( SELECT 1
   FROM conversations c
  WHERE (((c.user1_id = users.id) AND (c.user2_id = (select auth.uid()))) OR ((c.user2_id = users.id) AND (c.user1_id = (select auth.uid()))) OR ((c.business_id IS NOT NULL) AND ((c.user1_id = users.id) OR (c.user2_id = users.id)) AND ((EXISTS ( SELECT 1
           FROM businesses b
          WHERE ((b.id = c.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR is_active_staff_of(c.business_id))))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'voucher_usages' AND policyname = 'Authenticated users can record own voucher usage') THEN
    EXECUTE $pol$ALTER POLICY "Authenticated users can record own voucher usage" ON public."voucher_usages" WITH CHECK (((user_id = (select auth.uid())) OR (EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = voucher_usages.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR ((to_regprocedure('public.is_business_manager(uuid)'::text) IS NOT NULL) AND is_business_manager(business_id))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vouchers' AND policyname = 'Vouchers delete policy') THEN
    EXECUTE $pol$ALTER POLICY "Vouchers delete policy" ON public."vouchers" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = vouchers.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = vouchers.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.role = ANY (ARRAY['tenant_admin'::text, 'manager'::text])) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vouchers' AND policyname = 'Vouchers insert policy') THEN
    EXECUTE $pol$ALTER POLICY "Vouchers insert policy" ON public."vouchers" WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = vouchers.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = vouchers.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'vouchers' AND policyname = 'Vouchers update policy') THEN
    EXECUTE $pol$ALTER POLICY "Vouchers update policy" ON public."vouchers" USING (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = vouchers.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = vouchers.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text)))))) WITH CHECK (((EXISTS ( SELECT 1
   FROM businesses b
  WHERE ((b.id = vouchers.business_id) AND (b.owner_user_id = (select auth.uid()))))) OR (EXISTS ( SELECT 1
   FROM team_members tm
  WHERE ((tm.business_id = vouchers.business_id) AND (tm.user_id = (select auth.uid())) AND (tm.status = 'active'::text)))) OR (EXISTS ( SELECT 1
   FROM user_roles ur
  WHERE ((ur.user_id = (select auth.uid())) AND (ur.role = 'super_admin'::text))))));$pol$;
  END IF;
END $$;
