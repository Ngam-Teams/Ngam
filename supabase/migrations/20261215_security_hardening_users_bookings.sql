-- ==============================================================================
-- SECURITY PATCH: HARDEN USERS & BOOKINGS (ANTI ACCOUNT TAKEOVER & PAYMENT FORGERY)
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_hardening_users_bookings.sql
-- ==============================================================================
-- Nota: "current_user" ialah 'authenticated'/'anon' bila diubah terus oleh client
-- (PostgREST). Fungsi SECURITY DEFINER, webhook (service_role) & SQL Editor
-- berjalan sebagai role lain, jadi aliran sah tidak terjejas.

-- ------------------------------------------------------------------------------
-- 1. USERS: client TIDAK boleh ubah role / user_balance / user_email sendiri
--    (sebelum ini policy UPDATE hanya semak id, jadi sesiapa boleh set
--     role='admin' atau user_balance=99999 pada akaun sendiri).
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_users_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      NEW.role := OLD.role;
    END IF;
    IF NEW.user_balance IS DISTINCT FROM OLD.user_balance THEN
      NEW.user_balance := OLD.user_balance;
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id THEN
      NEW.id := OLD.id;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_users_privileged_columns ON public.users;
CREATE TRIGGER trg_guard_users_privileged_columns
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_users_privileged_columns();

-- Insert profil sendiri: paksa role biasa & baki 0 (elak daftar terus sebagai admin / baki palsu)
CREATE OR REPLACE FUNCTION public.guard_users_insert_defaults()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user IN ('authenticated', 'anon') THEN
    IF NEW.role IS NULL OR NEW.role NOT IN ('customer', 'business') THEN
      NEW.role := 'customer';
    END IF;
    NEW.user_balance := 0;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_users_insert_defaults ON public.users;
CREATE TRIGGER trg_guard_users_insert_defaults
  BEFORE INSERT ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_users_insert_defaults();

-- Pengguna tanpa log masuk (anon) hanya boleh nampak nama & avatar (bukan telefon,
-- email, alamat, tarikh lahir, baki, token FCM).
REVOKE SELECT ON public.users FROM anon;
GRANT SELECT (id, user_name, user_avatar_url) ON public.users TO anon;

-- ------------------------------------------------------------------------------
-- 2. BOOKINGS: tutup bacaan awam (nama/telefon pelanggan terdedah)
--    Ketersediaan slot kekal berfungsi melalui RPC get_booked_slots().
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
DROP POLICY IF EXISTS "Customers read own bookings" ON public.bookings;
CREATE POLICY "Customers read own bookings"
  ON public.bookings FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR (booking_metadata->>'customer_auth_id') = auth.uid()::text
  );
-- (Peniaga, staf & super_admin masih dilindungi policy
--  "Business owners can view and manage their bookings".)

-- INSERT: pelanggan hanya boleh cipta tempahan atas nama sendiri, status holding/pending
DROP POLICY IF EXISTS "Users can insert booking hold" ON public.bookings;
CREATE POLICY "Users can insert booking hold"
  ON public.bookings FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = auth.uid()
    AND status IN ('holding', 'pending')
  );

-- ------------------------------------------------------------------------------
-- 3. BOOKINGS: client pelanggan TIDAK boleh palsukan bayaran
--    payment_status/paid_at/chip_purchase_id hanya boleh diubah oleh webhook
--    (service_role / SECURITY DEFINER) atau peniaga/staf/admin kedai tersebut.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_booking_payment_fields()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := FALSE;
  v_old_meta JSONB;
  v_new_meta JSONB;
  k TEXT;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW; -- webhook / fungsi server / SQL Editor
  END IF;

  v_is_merchant :=
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = NEW.business_id AND b.owner_user_id = auth.uid())
    OR public.is_active_staff_of(NEW.business_id)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin');

  IF v_is_merchant THEN
    RETURN NEW;
  END IF;

  v_new_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);

  IF TG_OP = 'INSERT' THEN
    -- Tempahan baharu oleh pelanggan: buang medan bayaran yang dipalsukan
    FOREACH k IN ARRAY ARRAY['paid_at', 'chip_purchase_id'] LOOP
      v_new_meta := v_new_meta - k;
    END LOOP;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := jsonb_set(v_new_meta, '{payment_status}', '"pending"'::jsonb, true);
    END IF;
    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  -- UPDATE oleh pelanggan: kekalkan nilai bayaran asal (hanya webhook boleh ubah)
  v_old_meta := COALESCE(OLD.booking_metadata, '{}'::jsonb);
  FOREACH k IN ARRAY ARRAY['payment_status', 'paid_at', 'chip_purchase_id'] LOOP
    IF v_old_meta ? k THEN
      v_new_meta := jsonb_set(v_new_meta, ARRAY[k], v_old_meta->k, true);
    ELSE
      v_new_meta := v_new_meta - k;
    END IF;
  END LOOP;
  NEW.booking_metadata := v_new_meta;

  -- Pelanggan tidak boleh tukar pemilik / kedai tempahan
  NEW.business_id := OLD.business_id;
  NEW.customer_id := OLD.customer_id;

  -- Pelanggan tidak boleh terus set confirmed/in_progress/completed
  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('holding', 'pending', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_00_guard_booking_payment_fields ON public.bookings;
CREATE TRIGGER trg_00_guard_booking_payment_fields
  BEFORE INSERT OR UPDATE ON public.bookings
  FOR EACH ROW EXECUTE FUNCTION public.guard_booking_payment_fields();

-- ------------------------------------------------------------------------------
-- 4. Auto-promote (holding -> pending) kini hanya oleh webhook / server,
--    bukan oleh client yang memalsukan payment_status.
-- ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auto_promote_paid_holding_booking()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF current_user NOT IN ('authenticated', 'anon')
     AND LOWER(COALESCE(NEW.status, '')) = 'holding'
     AND LOWER(COALESCE(NEW.booking_metadata->>'payment_status', '')) = 'paid' THEN
    NEW.status := 'pending';
  END IF;
  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
