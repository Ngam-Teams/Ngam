-- ==============================================================================
-- SECURITY PATCH: LOCK FINANCIAL LEDGER TABLES FROM CLIENT WRITES
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_lock_financial_tables.sql
-- ==============================================================================
-- Masalah: policy "Users insert own wallet transactions" membenarkan mana-mana
-- pengguna memasukkan rekod 'topup' / 'refund' / 'earning' dengan jumlah sendiri
-- ke dalam sejarah dompet mereka (rekod kewangan palsu).
-- Tiada kod app menulis ke jadual-jadual ini (hanya baca). Semua penulisan sah
-- dibuat oleh webhook (service_role) atau fungsi SECURITY DEFINER.
-- Idempotent: selamat dijalankan berulang kali.

DROP POLICY IF EXISTS "Users insert own wallet transactions" ON public.wallet_transactions;

DO $$
DECLARE
  t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'wallet_transactions',
    'merchant_balances',
    'merchant_ledger_entries',
    'payout_requests',
    'processed_payment_webhooks',
    'business_platform_transactions'
  ] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.%I FROM anon, authenticated', t);
    END IF;
  END LOOP;
END $$;

NOTIFY pgrst, 'reload schema';
