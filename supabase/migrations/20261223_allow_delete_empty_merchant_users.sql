-- ==============================================================================
-- USER & AUTH: ALLOW DELETING ZERO-BALANCE MERCHANT USERS
-- Tarikh : 2026-12-23
-- Fail   : 20261223_allow_delete_empty_merchant_users.sql
-- ==============================================================================
-- Punca ralat "Database error deleting user" di Supabase Dashboard:
--   1. Trigger `trg_auto_init_merchant_balance` auto-cipta baris RM 0 dalam
--      `public.merchant_balances` sebaik sahaja rekod `public.businesses` dicipta.
--   2. Lajur `merchant_balances.business_id` mempunyai kekangan `ON DELETE RESTRICT`.
--   3. Apabila Admin padam pengguna dari Auth Dashboard, `auth.users` cuba cascade
--      padam `businesses`, tetapi tersekat oleh baris RM 0 di `merchant_balances`.
--
-- Penyelesaian Selamat (Fintech-Safe):
--   - Jika kedai mempunyai baki RM 0 dan SIFAR transaksi (`merchant_ledger_entries`
--     & `payout_requests`), auto-padam baris kosong `merchant_balances` sebelum
--     `businesses` dipadam.
--   - Jika kedai mempunyai baki > RM 0 atau sejarah transaksi sebenar, kekangan
--     tetap melindunginya daripada terpadam secara tidak sengaja.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.cleanup_empty_merchant_balance_before_delete()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_has_money BOOLEAN := FALSE;
  v_has_ledger BOOLEAN := FALSE;
  v_has_payout BOOLEAN := FALSE;
BEGIN
  -- 1. Semak jika ada baki / jualan sebenar
  SELECT EXISTS (
    SELECT 1
    FROM public.merchant_balances
    WHERE business_id = OLD.id
      AND (
        available_balance_cents > 0
        OR pending_payout_cents > 0
        OR lifetime_gross_cents > 0
        OR lifetime_net_cents > 0
      )
  ) INTO v_has_money;

  -- 2. Semak jika ada rekod lejar kewangan
  SELECT EXISTS (
    SELECT 1
    FROM public.merchant_ledger_entries
    WHERE business_id = OLD.id
  ) INTO v_has_ledger;

  -- 3. Semak jika ada rekod permintaan pengeluaran (payout)
  SELECT EXISTS (
    SELECT 1
    FROM public.payout_requests
    WHERE business_id = OLD.id
  ) INTO v_has_payout;

  -- Jika benar-benar kosong (akaun ujian / RM 0 / tiada transaksi), padam baris baki kosong
  IF NOT v_has_money AND NOT v_has_ledger AND NOT v_has_payout THEN
    DELETE FROM public.merchant_balances WHERE business_id = OLD.id;
  END IF;

  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_cleanup_empty_merchant_balance_before_delete ON public.businesses;
CREATE TRIGGER trg_cleanup_empty_merchant_balance_before_delete
  BEFORE DELETE ON public.businesses
  FOR EACH ROW
  EXECUTE FUNCTION public.cleanup_empty_merchant_balance_before_delete();

-- Semakan pantas: senaraikan mana-mana FK lain yang masih RESTRICT/NO ACTION ke auth.users atau businesses
SELECT
  tc.table_schema || '.' || tc.table_name AS child_table,
  kcu.column_name AS child_column,
  ccu.table_schema || '.' || ccu.table_name AS parent_table,
  rc.delete_rule
FROM information_schema.table_constraints AS tc
JOIN information_schema.key_column_usage AS kcu
  ON tc.constraint_name = kcu.constraint_name
  AND tc.table_schema = kcu.table_schema
JOIN information_schema.referential_constraints AS rc
  ON tc.constraint_name = rc.constraint_name
  AND tc.constraint_schema = rc.constraint_schema
JOIN information_schema.constraint_column_usage AS ccu
  ON rc.unique_constraint_name = ccu.constraint_name
  AND rc.unique_constraint_schema = ccu.constraint_schema
WHERE tc.constraint_type = 'FOREIGN KEY'
  AND (
    (ccu.table_schema = 'auth' AND ccu.table_name = 'users')
    OR (ccu.table_schema = 'public' AND ccu.table_name IN ('users', 'businesses'))
  )
  AND rc.delete_rule IN ('RESTRICT', 'NO ACTION')
ORDER BY child_table, child_column;
