-- ==============================================================================
-- HOTFIX: PRE-LAUNCH SAFE CLEANUP OF TEST & MOCKUP DATA
-- Tarikh : 2026-12-19
-- Fail   : 20261219_prelaunch_safe_cleanup_test_data.sql
-- ==============================================================================
-- AMARAN PENTING:
-- 1. Jalankan skrip ini HANYA di projek PRODUCTION (ngam-prod) sebelum launch.
-- 2. JANGAN tukar struktur jadual — skrip ini HANYA memadam baris data ujian,
--    dan TIDAK menyentuh jadual, polisi RLS, triggers, atau fungsi RPC.
-- 3. WAJIB isi emel Super Admin anda di `v_admin_email` di bawah sebelum RUN.
--    Jika emel tidak diisi atau tidak dijumpai dalam auth.users, skrip akan
--    BERHENTI secara automatik (tiada apa-apa yang dipadam).
-- ==============================================================================

DO $$
DECLARE
  -- >>> TUKAR KEPADA EMEL SUPER ADMIN ANDA YANG SEBENAR <<<
  v_admin_email text := 'TUKAR_KEPADA_EMEL_ADMIN_ANDA@GMAIL.COM';

  -- (Pilihan) Jika ada business_id SEBENAR yang mahu DIKEKALKAN, masukkan UUID di sini:
  -- Contoh: ARRAY['11111111-2222-3333-4444-555555555555'::uuid]
  v_keep_business_ids uuid[] := ARRAY[]::uuid[];

  v_admin_id uuid;
  v_tbl text;
  v_transactional_tables text[] := ARRAY[
    'feed_likes',
    'feed_comments',
    'feed_saves',
    'feed_views',
    'feed_posts',
    'messages',
    'conversations',
    'notifications',
    'reviews',
    'disputes',
    'support_tickets',
    'voucher_usages',
    'vouchers',
    'queue_tickets',
    'order_items',
    'orders',
    'bookings',
    'loyalty_cards',
    'wallet_transactions',
    'payout_requests',
    'invoices'
  ];
BEGIN
  -- 1. SAFETY GUARD: Pastikan emel admin telah diisi & wujud dalam auth.users
  IF v_admin_email IS NULL OR TRIM(v_admin_email) = '' OR v_admin_email LIKE 'TUKAR_%' THEN
    RAISE EXCEPTION 'DIBATALKAN: Sila tukar v_admin_email kepada emel Super Admin anda dahulu sebelum RUN.';
  END IF;

  SELECT id INTO v_admin_id
  FROM auth.users
  WHERE LOWER(email) = LOWER(TRIM(v_admin_email))
  LIMIT 1;

  IF v_admin_id IS NULL THEN
    RAISE EXCEPTION 'DIBATALKAN: Akaun Super Admin (%) tidak dijumpai dalam auth.users. Tiada data dipadam.', v_admin_email;
  END IF;

  RAISE NOTICE 'Super Admin disahkan: % (ID: %)', v_admin_email, v_admin_id;

  -- 2. Padam semua data transaksi & feed ujian (jika jadual wujud)
  FOREACH v_tbl IN ARRAY v_transactional_tables LOOP
    IF to_regclass('public.' || v_tbl) IS NOT NULL THEN
      EXECUTE format('DELETE FROM public.%I', v_tbl);
      RAISE NOTICE 'Dibersihkan: public.%', v_tbl;
    END IF;
  END LOOP;

  -- 3. Padam produk, servis, staf, tetapan & kedai ujian (kecuali v_keep_business_ids)
  IF to_regclass('public.products') IS NOT NULL THEN
    DELETE FROM public.products WHERE NOT (business_id = ANY(v_keep_business_ids));
  END IF;
  IF to_regclass('public.services') IS NOT NULL THEN
    DELETE FROM public.services WHERE NOT (business_id = ANY(v_keep_business_ids));
  END IF;
  IF to_regclass('public.team_members') IS NOT NULL THEN
    DELETE FROM public.team_members WHERE NOT (business_id = ANY(v_keep_business_ids));
  END IF;
  IF to_regclass('public.business_settings') IS NOT NULL THEN
    DELETE FROM public.business_settings WHERE NOT (business_id = ANY(v_keep_business_ids));
  END IF;
  IF to_regclass('public.businesses') IS NOT NULL THEN
    DELETE FROM public.businesses WHERE NOT (id = ANY(v_keep_business_ids));
  END IF;

  -- 4. Padam semua pengguna ujian KECUALI Super Admin (dan pemilik kedai yang dikekalkan)
  IF to_regclass('public.users') IS NOT NULL THEN
    DELETE FROM public.users
    WHERE id <> v_admin_id
      AND id NOT IN (
        SELECT owner_user_id FROM public.businesses WHERE id = ANY(v_keep_business_ids)
      );
  END IF;

  DELETE FROM auth.users
  WHERE id <> v_admin_id
    AND id NOT IN (
      SELECT owner_user_id FROM public.businesses WHERE id = ANY(v_keep_business_ids)
    );

  RAISE NOTICE 'SELESAI: Semua data ujian telah dibersihkan. Akaun Super Admin (%) & semua RLS/RPC kekal selamat.', v_admin_email;
END $$;
