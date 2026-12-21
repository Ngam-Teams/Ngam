-- ==============================================================================
-- HOTFIX: STAGING FULL DATABASE BOOTSTRAP (ALL REPOS + GAP-FILL VERIFIED)
-- Tarikh : 2026-12-21
-- Fail   : STAGING_FULL_BOOTSTRAP.sql
-- Jumlah : 58 fail migrasi + Gap-Fill Patch (100% kod 4 repo)
-- ==============================================================================
SET search_path = public, extensions;

-- >>> START: Ngam/supabase/migrations/ngam_database.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM UNIFIED DATABASE SCHEMA (ngam_database.sql)
-- Applications: Ngam (Customer), Ngam Admin (Super Admin), Ngam Business (Merchant), Ngam Teams (Staff)
-- Database Engine: Supabase PostgreSQL 15+
-- =========================================================================================

-- Enable Required Extensions
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";
DO $$ BEGIN
  CREATE EXTENSION IF NOT EXISTS "pg_cron" WITH SCHEMA extensions;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- =========================================================================================
-- 1. CORE IDENTITY & ROLES LAYER
-- =========================================================================================

-- 1.1 Global User Roles Table (Controls Authorization across all 4 apps)
CREATE TABLE IF NOT EXISTS public.user_roles (
  user_id    UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role       TEXT NOT NULL CHECK (role IN ('super_admin', 'tenant_admin', 'staff', 'customer')),
  created_at TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Users read own role" ON public.user_roles;
  DROP POLICY IF EXISTS "Users insert own role" ON public.user_roles;
  DROP POLICY IF EXISTS "Super admins all access user_roles" ON public.user_roles;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Users read own role" ON public.user_roles;
CREATE POLICY "Users read own role"
  ON public.user_roles FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users insert own role" ON public.user_roles;
CREATE POLICY "Users insert own role"
  ON public.user_roles FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Super admins all access user_roles" ON public.user_roles;
CREATE POLICY "Super admins all access user_roles"
  ON public.user_roles FOR ALL TO authenticated
  USING (EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'));

-- 1.2 Customer / Public Users Profile Table (Pure Customer Profile - No Runner Logic)
CREATE TABLE IF NOT EXISTS public.users (
  id                      UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role                    VARCHAR(50) NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'business', 'admin')),
  user_name               VARCHAR(255),
  user_email              VARCHAR(255),
  user_phone              VARCHAR(50),
  user_bio                TEXT,
  user_gender             VARCHAR(20),
  user_birth_date         DATE,
  user_address            TEXT,
  user_address_lat        DOUBLE PRECISION,
  user_address_lng        DOUBLE PRECISION,
  user_avatar_url         VARCHAR,
  user_fcm_token          TEXT,
  user_balance            DECIMAL(10, 2) DEFAULT 0.00,
  created_at              TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL,
  updated_at              TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Users can be viewed by anyone" ON public.users;
  DROP POLICY IF EXISTS "Users can insert their own profile" ON public.users;
  DROP POLICY IF EXISTS "Users can update their own profile" ON public.users;
  DROP POLICY IF EXISTS "Users can delete their own profile" ON public.users;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Users can be viewed by anyone" ON public.users;
CREATE POLICY "Users can be viewed by anyone" 
  ON public.users FOR SELECT USING (true);

DROP POLICY IF EXISTS "Users can insert their own profile" ON public.users;
CREATE POLICY "Users can insert their own profile" 
  ON public.users FOR INSERT WITH CHECK (auth.uid() = id);

DROP POLICY IF EXISTS "Users can update their own profile" ON public.users;
CREATE POLICY "Users can update their own profile" 
  ON public.users FOR UPDATE USING (auth.uid() = id);

DROP POLICY IF EXISTS "Users can delete their own profile" ON public.users;
CREATE POLICY "Users can delete their own profile" 
  ON public.users FOR DELETE USING (auth.uid() = id);


-- =========================================================================================
-- 2. BUSINESS & STORE MANAGEMENT LAYER (CENTRAL ANCHOR)
-- =========================================================================================

-- 2.1 Core Businesses Table
CREATE TABLE IF NOT EXISTS public.businesses (
  id                           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_user_id                UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  business_name                TEXT NOT NULL,
  business_industry            TEXT NOT NULL DEFAULT 'services' CHECK (business_industry IN ('fnb', 'barber', 'retail', 'services')),
  business_registration_number TEXT NOT NULL DEFAULT 'PENDING-REG',
  sst_number                   TEXT,
  business_logo_url            TEXT,
  business_cover_url           TEXT,
  address_line                 TEXT NOT NULL DEFAULT '',
  postcode                     TEXT NOT NULL DEFAULT '',
  business_city                TEXT NOT NULL DEFAULT '',
  state                        TEXT NOT NULL DEFAULT '',
  business_country             TEXT DEFAULT 'Malaysia',
  business_email               TEXT,
  business_phone               TEXT,
  business_website             TEXT,
  business_subscription_tier   TEXT DEFAULT 'free',
  latitude                     FLOAT8,
  longitude                    FLOAT8,
  platform_fee_percent         NUMERIC NOT NULL DEFAULT 2.0 CHECK (platform_fee_percent >= 0.0), -- Configurable fee per business (default 2%)
  status                       TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('trial', 'active', 'suspended')),
  created_at                   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.businesses ENABLE ROW LEVEL SECURITY;

-- Ensure an owner cannot accidentally create multiple businesses with the exact same name
CREATE UNIQUE INDEX IF NOT EXISTS idx_businesses_owner_unique_name 
  ON public.businesses (owner_user_id, LOWER(TRIM(business_name)));

DO $$ BEGIN
  DROP POLICY IF EXISTS "Public can view active businesses" ON public.businesses;
  DROP POLICY IF EXISTS "Owners manage own business" ON public.businesses;
  DROP POLICY IF EXISTS "Super admins manage all businesses" ON public.businesses;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- Anyone (customers in Ngam) can view active businesses on the explore map
DROP POLICY IF EXISTS "Public can view active businesses" ON public.businesses;
CREATE POLICY "Public can view active businesses"
  ON public.businesses FOR SELECT 
  USING (status != 'suspended' OR auth.uid() = owner_user_id);

DROP POLICY IF EXISTS "Owners manage own business" ON public.businesses;
CREATE POLICY "Owners manage own business"
  ON public.businesses FOR ALL TO authenticated
  USING (auth.uid() = owner_user_id)
  WITH CHECK (auth.uid() = owner_user_id);

DROP POLICY IF EXISTS "Super admins manage all businesses" ON public.businesses;
CREATE POLICY "Super admins manage all businesses"
  ON public.businesses FOR ALL TO authenticated
  USING (EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'));

-- 2.1b Pre-create team_members & core authorization helpers before downstream FKs/policies
CREATE TABLE IF NOT EXISTS public.team_members (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id   UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  staff_code    TEXT NOT NULL,
  name          TEXT NOT NULL,
  email         TEXT NOT NULL,
  phone         TEXT,
  department    TEXT NOT NULL DEFAULT 'General',
  designation   TEXT NOT NULL DEFAULT 'Staff',
  role          TEXT NOT NULL DEFAULT 'staff' CHECK (role IN ('tenant_admin', 'staff', 'manager', 'cashier')),
  reporting_to  TEXT,
  office_base   TEXT,
  joined_date   DATE NOT NULL DEFAULT CURRENT_DATE,
  status        TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'pending_invite', 'inactive')),
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
  ) OR EXISTS (
    SELECT 1 FROM public.users u
    WHERE u.id = auth.uid() AND u.role = 'admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  );
$$;

CREATE OR REPLACE FUNCTION public.is_business_owner_or_staff(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  ) OR EXISTS (
    SELECT 1 FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status != 'inactive'
  );
$$;

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_business_owner(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_business_owner(UUID) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.is_business_owner_or_staff(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_business_owner_or_staff(UUID) TO authenticated, service_role;

-- 2.2 Business Compliance & Banking (Super Admin / Owner Only)
CREATE TABLE IF NOT EXISTS public.business_compliance (
  business_id      UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  bank_name        TEXT,
  account_holder   TEXT,
  account_number   TEXT,
  epf_number       TEXT,
  socso_number     TEXT,
  eis_number       TEXT
);

ALTER TABLE public.business_compliance ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Compliance owner and admin access" ON public.business_compliance;
CREATE POLICY "Compliance owner and admin access"
  ON public.business_compliance FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_compliance.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 2.3 Business Settings & Operating Hours
CREATE TABLE IF NOT EXISTS public.business_settings (
  business_id      UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  operating_hours  JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_halal         BOOLEAN NOT NULL DEFAULT FALSE,
  total_chairs     INTEGER DEFAULT 1,
  slot_duration    INTEGER NOT NULL DEFAULT 30
);

ALTER TABLE public.business_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Settings public view" ON public.business_settings;
CREATE POLICY "Settings public view"
  ON public.business_settings FOR SELECT USING (true);

DROP POLICY IF EXISTS "Settings owner and admin access" ON public.business_settings;
CREATE POLICY "Settings owner and admin access"
  ON public.business_settings FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_settings.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 2.4 Super Admin Tenant View
DROP VIEW IF EXISTS public.admin_tenant_view CASCADE;
CREATE VIEW public.admin_tenant_view AS
SELECT b.*
FROM public.businesses b
JOIN public.user_roles ur ON ur.user_id = auth.uid()
WHERE ur.role = 'super_admin';


-- =========================================================================================
-- 3. PRODUCTS & CATALOGUE LAYER
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.business_products (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shop_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  name        TEXT NOT NULL,
  item_type   TEXT NOT NULL DEFAULT 'product' CHECK (item_type IN ('product', 'service')),
  price       NUMERIC(10, 2) NOT NULL CHECK (price >= 0),
  compare_at_price NUMERIC(10, 2),
  cost_price  NUMERIC(10, 2),
  tax_rate    NUMERIC(5, 2) DEFAULT 0.00,
  category    TEXT DEFAULT 'General',
  sub_category TEXT,
  description TEXT DEFAULT '',
  sku         TEXT,
  barcode     TEXT,
  stock       INTEGER NOT NULL DEFAULT 0,
  track_inventory BOOLEAN NOT NULL DEFAULT TRUE,
  low_stock_threshold INTEGER DEFAULT 5,
  unit        TEXT DEFAULT 'pcs',
  tags        TEXT[] DEFAULT '{}',
  is_active   BOOLEAN NOT NULL DEFAULT TRUE,
  is_featured BOOLEAN NOT NULL DEFAULT FALSE,
  is_halal    BOOLEAN NOT NULL DEFAULT FALSE,
  variants    JSONB DEFAULT '[]'::jsonb,
  modifiers   JSONB DEFAULT '[]'::jsonb,
  -- Service-specific attributes:
  duration_minutes INTEGER DEFAULT 30,
  buffer_minutes   INTEGER DEFAULT 0,
  deposit_amount   NUMERIC(10, 2) DEFAULT 0.00,
  service_location TEXT DEFAULT 'in_store' CHECK (service_location IN ('in_store', 'mobile_service', 'online')),
  max_pax          INTEGER DEFAULT 1,
  image_url   TEXT,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

-- Ensure all columns exist on existing databases
ALTER TABLE public.business_products 
  ADD COLUMN IF NOT EXISTS item_type TEXT NOT NULL DEFAULT 'product' CHECK (item_type IN ('product', 'service')),
  ADD COLUMN IF NOT EXISTS compare_at_price NUMERIC(10, 2),
  ADD COLUMN IF NOT EXISTS cost_price NUMERIC(10, 2),
  ADD COLUMN IF NOT EXISTS tax_rate NUMERIC(5, 2) DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS sub_category TEXT,
  ADD COLUMN IF NOT EXISTS barcode TEXT,
  ADD COLUMN IF NOT EXISTS track_inventory BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS low_stock_threshold INTEGER DEFAULT 5,
  ADD COLUMN IF NOT EXISTS unit TEXT DEFAULT 'pcs',
  ADD COLUMN IF NOT EXISTS tags TEXT[] DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS is_featured BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS is_halal BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS variants JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS modifiers JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS duration_minutes INTEGER DEFAULT 30,
  ADD COLUMN IF NOT EXISTS buffer_minutes INTEGER DEFAULT 0,
  ADD COLUMN IF NOT EXISTS deposit_amount NUMERIC(10, 2) DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS service_location TEXT DEFAULT 'in_store' CHECK (service_location IN ('in_store', 'mobile_service', 'online')),
  ADD COLUMN IF NOT EXISTS max_pax INTEGER DEFAULT 1;

ALTER TABLE public.business_products ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Public can view active products" ON public.business_products;
  DROP POLICY IF EXISTS "Owners manage products" ON public.business_products;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Public can view active products"
  ON public.business_products FOR SELECT 
  USING (is_active = true OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()));

DROP POLICY IF EXISTS "Owners manage products" ON public.business_products;
CREATE POLICY "Owners manage products"
  ON public.business_products FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Compatibility view aliasing is_active as is_available for POS
DROP VIEW IF EXISTS public.products CASCADE;
CREATE VIEW public.products AS
SELECT 
  id,
  shop_id,
  name,
  item_type,
  price,
  compare_at_price,
  cost_price,
  tax_rate,
  category,
  sub_category,
  description,
  sku,
  barcode,
  stock,
  track_inventory,
  low_stock_threshold,
  unit,
  tags,
  is_active AS is_available,
  is_featured,
  is_halal,
  variants,
  modifiers,
  duration_minutes,
  buffer_minutes,
  deposit_amount,
  service_location,
  max_pax,
  image_url,
  created_at
FROM public.business_products;


-- =========================================================================================
-- 4. ORDERS & POS LAYER
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.orders (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id   UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  owner_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  customer_id   UUID REFERENCES public.users(id) ON DELETE SET NULL,
  total         NUMERIC(10, 2) NOT NULL CHECK (total >= 0),
  status        TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('pending', 'completed', 'cancelled')),
  source        TEXT NOT NULL DEFAULT 'pos' CHECK (source IN ('pos', 'online')),
  customer_name TEXT,
  notes         TEXT,
  payment_method TEXT DEFAULT 'cash',
  payment_splits JSONB DEFAULT '[]'::jsonb,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.orders 
  ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'cash',
  ADD COLUMN IF NOT EXISTS payment_splits JSONB DEFAULT '[]'::jsonb;

ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Orders read policy" ON public.orders;
CREATE POLICY "Orders read policy"
  ON public.orders FOR SELECT TO authenticated
  USING (
    owner_user_id = auth.uid() OR
    customer_id = auth.uid() OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = orders.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Orders insert policy" ON public.orders;
CREATE POLICY "Orders insert policy"
  ON public.orders FOR INSERT TO authenticated
  WITH CHECK (
    owner_user_id = auth.uid() OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = orders.business_id AND b.owner_user_id = auth.uid())
  );

DROP POLICY IF EXISTS "Orders update policy" ON public.orders;
CREATE POLICY "Orders update policy"
  ON public.orders FOR UPDATE TO authenticated
  USING (
    owner_user_id = auth.uid() OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = orders.business_id AND b.owner_user_id = auth.uid())
  );

-- Order Items Table
CREATE TABLE IF NOT EXISTS public.order_items (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id     UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id   UUID REFERENCES public.business_products(id) ON DELETE SET NULL,
  product_name TEXT NOT NULL,
  quantity     INTEGER NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_price   NUMERIC(10, 2) NOT NULL,
  subtotal     NUMERIC(10, 2) NOT NULL
);

ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Order items read" ON public.order_items;
CREATE POLICY "Order items read"
  ON public.order_items FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND (o.owner_user_id = auth.uid() OR o.customer_id = auth.uid())));

DROP POLICY IF EXISTS "Order items insert" ON public.order_items;
CREATE POLICY "Order items insert"
  ON public.order_items FOR INSERT TO authenticated
  WITH CHECK (EXISTS (SELECT 1 FROM public.orders o WHERE o.id = order_items.order_id AND (o.owner_user_id = auth.uid() OR o.customer_id = auth.uid())));

-- 4.3 Walk-In Queue Tickets Layer
CREATE TABLE IF NOT EXISTS public.queue_tickets (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id      UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  ticket_number    TEXT NOT NULL,
  customer_name    TEXT NOT NULL,
  phone_number     TEXT,
  service_name     TEXT,
  service_id       UUID REFERENCES public.business_products(id) ON DELETE SET NULL,
  assigned_staff_id UUID REFERENCES public.team_members(id) ON DELETE SET NULL,
  assigned_staff_name TEXT,
  station_or_chair TEXT,
  status           TEXT NOT NULL DEFAULT 'waiting' CHECK (status IN ('waiting', 'calling', 'serving', 'completed', 'cancelled', 'no_show')),
  notes            TEXT,
  estimated_wait_minutes INTEGER DEFAULT 15,
  called_at        TIMESTAMPTZ,
  serving_at       TIMESTAMPTZ,
  completed_at     TIMESTAMPTZ,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.queue_tickets ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Queue tickets public select" ON public.queue_tickets;
  DROP POLICY IF EXISTS "Queue tickets public insert" ON public.queue_tickets;
  DROP POLICY IF EXISTS "Queue tickets management" ON public.queue_tickets;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Queue tickets public select" ON public.queue_tickets;
CREATE POLICY "Queue tickets public select"
  ON public.queue_tickets FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Queue tickets public insert" ON public.queue_tickets;
CREATE POLICY "Queue tickets public insert"
  ON public.queue_tickets FOR INSERT
  WITH CHECK (true);

DROP POLICY IF EXISTS "Queue tickets management" ON public.queue_tickets;
CREATE POLICY "Queue tickets management"
  ON public.queue_tickets FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = queue_tickets.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = queue_tickets.business_id AND tm.user_id = auth.uid() AND tm.status != 'inactive') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 4.6 Loyalty Programs & Stamp Cards
CREATE TABLE IF NOT EXISTS public.loyalty_programs (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id           UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  title                 TEXT NOT NULL DEFAULT 'Kad Cop Kesetiaan',
  total_stamps          INT NOT NULL DEFAULT 5,
  reward_title          TEXT NOT NULL DEFAULT 'Ganjaran Percuma',
  min_spend_per_stamp   NUMERIC(10,2) NOT NULL DEFAULT 0.00,
  is_active             BOOLEAN NOT NULL DEFAULT true,
  created_at            TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.loyalty_programs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Loyalty programs public read" ON public.loyalty_programs;
CREATE POLICY "Loyalty programs public read"
  ON public.loyalty_programs FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Loyalty programs management" ON public.loyalty_programs;
CREATE POLICY "Loyalty programs management"
  ON public.loyalty_programs FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = loyalty_programs.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

CREATE TABLE IF NOT EXISTS public.customer_loyalty_cards (
  id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  program_id             UUID NOT NULL REFERENCES public.loyalty_programs(id) ON DELETE CASCADE,
  business_id            UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_name          TEXT NOT NULL,
  customer_phone         TEXT NOT NULL DEFAULT '',
  current_stamps         INT NOT NULL DEFAULT 0,
  total_stamps_required  INT NOT NULL DEFAULT 5,
  total_rewards_redeemed INT NOT NULL DEFAULT 0,
  last_stamped_at        TIMESTAMPTZ DEFAULT NOW(),
  created_at             TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.customer_loyalty_cards ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Customer loyalty cards public read" ON public.customer_loyalty_cards;
CREATE POLICY "Customer loyalty cards public read"
  ON public.customer_loyalty_cards FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Customer loyalty cards management" ON public.customer_loyalty_cards;
CREATE POLICY "Customer loyalty cards management"
  ON public.customer_loyalty_cards FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = customer_loyalty_cards.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = customer_loyalty_cards.business_id AND tm.user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );


-- =========================================================================================
-- 5. TEAMS & STAFF MANAGEMENT LAYER (NGAM TEAMS BACKEND)
-- =========================================================================================

-- 5.1 Team Members / Staff Roster
CREATE TABLE IF NOT EXISTS public.team_members (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id   UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  staff_code    TEXT NOT NULL,
  name          TEXT NOT NULL,
  email         TEXT NOT NULL,
  phone         TEXT,
  department    TEXT NOT NULL DEFAULT 'General',
  designation   TEXT NOT NULL DEFAULT 'Staff',
  role          TEXT NOT NULL DEFAULT 'staff' CHECK (role IN ('tenant_admin', 'staff', 'manager', 'cashier')),
  reporting_to  TEXT,
  office_base   TEXT,
  joined_date   DATE NOT NULL DEFAULT CURRENT_DATE,
  status        TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'pending_invite', 'inactive')),
  created_at    TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.team_members ENABLE ROW LEVEL SECURITY;

-- Recursion-safe helper to verify whether current authenticated user is an active staff member of a business
CREATE OR REPLACE FUNCTION public.is_active_staff_of(
  p_business_id UUID,
  p_roles TEXT[] DEFAULT NULL
)
RETURNS BOOLEAN AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1
    FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status != 'inactive'
      AND (p_roles IS NULL OR tm.role = ANY(p_roles))
  );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Team members read" ON public.team_members;
  DROP POLICY IF EXISTS "Team members write" ON public.team_members;
  DROP POLICY IF EXISTS "Team members claim invite" ON public.team_members;
  DROP POLICY IF EXISTS "Staff can update own details" ON public.team_members;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1. Read: Staff can read own row or active coworkers, owners/managers can read their business staff
DROP POLICY IF EXISTS "Team members read" ON public.team_members;
CREATE POLICY "Team members read"
  ON public.team_members FOR SELECT TO authenticated
  USING (
    user_id = auth.uid() OR
    LOWER(email) = LOWER(COALESCE(auth.jwt()->>'email', '')) OR
    public.is_active_staff_of(team_members.business_id) OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = team_members.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 2. Owner / Active Tenant Admin / Manager Full Management
DROP POLICY IF EXISTS "Team members write" ON public.team_members;
CREATE POLICY "Team members write"
  ON public.team_members FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = team_members.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(team_members.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = team_members.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(team_members.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 3. Staff Self-Update: Active/pending staff can claim invite or update own non-inactive record safely
DROP POLICY IF EXISTS "Staff can update own details" ON public.team_members;
CREATE POLICY "Staff can update own details"
  ON public.team_members FOR UPDATE TO authenticated
  USING (
    status != 'inactive' AND (
      user_id = auth.uid() OR
      (user_id IS NULL AND LOWER(email) = LOWER(COALESCE(auth.jwt()->>'email', '')))
    )
  )
  WITH CHECK (
    status != 'inactive' AND (
      user_id = auth.uid() OR
      LOWER(email) = LOWER(COALESCE(auth.jwt()->>'email', ''))
    )
  );

-- 5.1.1 Automatic linking of staff members upon Supabase Auth signup
CREATE OR REPLACE FUNCTION public.handle_staff_auth_signup()
RETURNS TRIGGER AS $$
DECLARE
  v_matched_role TEXT;
BEGIN
  -- 1. Auto-link non-inactive team_members row matching email
  UPDATE public.team_members
  SET user_id = NEW.id,
      status = 'active'
  WHERE LOWER(email) = LOWER(NEW.email)
    AND status != 'inactive'
    AND (user_id IS NULL OR user_id = NEW.id);

  -- 2. If matched, assign appropriate global role in user_roles
  IF FOUND THEN
    SELECT CASE WHEN role = 'tenant_admin' THEN 'tenant_admin' ELSE 'staff' END
    INTO v_matched_role
    FROM public.team_members
    WHERE user_id = NEW.id
      AND status != 'inactive'
    ORDER BY created_at DESC
    LIMIT 1;

    INSERT INTO public.user_roles (user_id, role)
    VALUES (NEW.id, COALESCE(v_matched_role, 'staff'))
    ON CONFLICT (user_id) DO UPDATE
    SET role = EXCLUDED.role
    WHERE public.user_roles.role = 'customer';
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS trg_auto_link_staff_on_auth_signup ON auth.users;

CREATE TRIGGER trg_auto_link_staff_on_auth_signup
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_staff_auth_signup();

-- 5.1.2 Link staff member by Staff Code safely and atomically (bypasses RLS)
CREATE OR REPLACE FUNCTION public.fn_link_staff_by_code(
  p_staff_code TEXT,
  p_user_id UUID,
  p_user_email TEXT DEFAULT ''
)
RETURNS JSONB AS $$
DECLARE
  v_member RECORD;
  v_biz RECORD;
  v_global_role TEXT;
BEGIN
  -- Look up member by staff_code (case-insensitive, trimmed)
  SELECT * INTO v_member
  FROM public.team_members
  WHERE LOWER(TRIM(staff_code)) = LOWER(TRIM(p_staff_code))
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false, 
      'message', 'Staff code "' || COALESCE(p_staff_code, '') || '" was not found. Please verify with your store owner.'
    );
  END IF;

  -- Reject deactivated staff accounts
  IF v_member.status = 'inactive' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This staff account has been deactivated. Please contact your store manager.'
    );
  END IF;

  -- Prevent hijacking a code already claimed by another user
  IF v_member.user_id IS NOT NULL AND v_member.user_id != p_user_id THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'This staff code is already linked to another user account.'
    );
  END IF;

  -- Verify business exists
  SELECT * INTO v_biz
  FROM public.businesses
  WHERE id = v_member.business_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object(
      'success', false, 
      'message', 'Associated business not found.'
    );
  END IF;

  -- Link user
  UPDATE public.team_members
  SET 
    user_id = p_user_id,
    email = COALESCE(NULLIF(TRIM(p_user_email), ''), email),
    status = 'active'
  WHERE id = v_member.id;

  v_global_role := CASE WHEN v_member.role = 'tenant_admin' THEN 'tenant_admin' ELSE 'staff' END;

  -- Assign appropriate role in user_roles
  INSERT INTO public.user_roles (user_id, role)
  VALUES (p_user_id, v_global_role)
  ON CONFLICT (user_id) DO UPDATE
  SET role = EXCLUDED.role
  WHERE public.user_roles.role = 'customer';

  RETURN jsonb_build_object(
    'success', true, 
    'message', 'Successfully linked to ' || v_biz.business_name || '!',
    'business_id', v_biz.id,
    'business_name', v_biz.business_name,
    'role', v_member.role,
    'staff_code', v_member.staff_code,
    'name', v_member.name
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

GRANT EXECUTE ON FUNCTION public.fn_link_staff_by_code(TEXT, UUID, TEXT) TO authenticated;

-- 5.2 Staff Attendance Tracking
CREATE TABLE IF NOT EXISTS public.staff_attendance (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id    UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  date           DATE NOT NULL DEFAULT CURRENT_DATE,
  check_in_time  TIMESTAMPTZ,
  check_out_time TIMESTAMPTZ,
  status         TEXT NOT NULL DEFAULT 'present' CHECK (status IN ('present', 'late', 'absent', 'on_leave')),
  created_at     TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT staff_attendance_user_date_key UNIQUE (business_id, user_id, date)
);

ALTER TABLE public.staff_attendance ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Attendance read" ON public.staff_attendance;
  DROP POLICY IF EXISTS "Attendance write" ON public.staff_attendance;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Attendance read"
  ON public.staff_attendance FOR SELECT TO authenticated
  USING (
    user_id = auth.uid() OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_attendance.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_attendance.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Attendance write" ON public.staff_attendance;
CREATE POLICY "Attendance write"
  ON public.staff_attendance FOR ALL TO authenticated
  USING (
    (user_id = auth.uid() AND public.is_active_staff_of(staff_attendance.business_id)) OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_attendance.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_attendance.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    (user_id = auth.uid() AND public.is_active_staff_of(staff_attendance.business_id)) OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_attendance.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_attendance.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5.3 Staff Leave Requests
CREATE TABLE IF NOT EXISTS public.staff_leaves (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  leave_type  TEXT NOT NULL CHECK (leave_type IN ('Annual Leave', 'Medical Leave', 'Emergency Leave', 'Unpaid Leave')),
  start_date  DATE NOT NULL,
  end_date    DATE NOT NULL,
  days_count  INTEGER NOT NULL DEFAULT 1,
  reason      TEXT NOT NULL,
  status      TEXT NOT NULL DEFAULT 'Pending' CHECK (status IN ('Pending', 'Approved', 'Rejected')),
  approved_by UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.staff_leaves ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Leaves read and manage" ON public.staff_leaves;
  DROP POLICY IF EXISTS "Leaves read" ON public.staff_leaves;
  DROP POLICY IF EXISTS "Leaves staff insert" ON public.staff_leaves;
  DROP POLICY IF EXISTS "Leaves manager manage" ON public.staff_leaves;
  DROP POLICY IF EXISTS "Leaves manager delete" ON public.staff_leaves;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Leaves read" ON public.staff_leaves;
CREATE POLICY "Leaves read"
  ON public.staff_leaves FOR SELECT TO authenticated
  USING (
    user_id = auth.uid() OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_leaves.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_leaves.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Leaves staff insert" ON public.staff_leaves;
CREATE POLICY "Leaves staff insert"
  ON public.staff_leaves FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = auth.uid() AND public.is_active_staff_of(staff_leaves.business_id) AND status = 'Pending') OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_leaves.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_leaves.business_id, ARRAY['tenant_admin', 'manager'])
  );

DROP POLICY IF EXISTS "Leaves manager manage" ON public.staff_leaves;
CREATE POLICY "Leaves manager manage"
  ON public.staff_leaves FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_leaves.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_leaves.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Leaves manager delete" ON public.staff_leaves;
CREATE POLICY "Leaves manager delete"
  ON public.staff_leaves FOR DELETE TO authenticated
  USING (
    (user_id = auth.uid() AND status = 'Pending') OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_leaves.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_leaves.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5.4 Internal Business Announcements
CREATE TABLE IF NOT EXISTS public.business_announcements (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  author_id   UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  author_name TEXT NOT NULL DEFAULT 'Management',
  title       TEXT NOT NULL,
  body        TEXT NOT NULL,
  priority    TEXT NOT NULL DEFAULT 'Info' CHECK (priority IN ('Important', 'Info', 'Reminder', 'Notice')),
  is_pinned   BOOLEAN NOT NULL DEFAULT FALSE,
  created_at  TIMESTAMPTZ DEFAULT NOW()
);

ALTER TABLE public.business_announcements ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Announcements read" ON public.business_announcements;
  DROP POLICY IF EXISTS "Announcements write" ON public.business_announcements;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Announcements read"
  ON public.business_announcements FOR SELECT TO authenticated
  USING (
    public.is_active_staff_of(business_announcements.business_id) OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_announcements.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Announcements write" ON public.business_announcements;
CREATE POLICY "Announcements write"
  ON public.business_announcements FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_announcements.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(business_announcements.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_announcements.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(business_announcements.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5.2 Staff Compensation & Payroll Settings
CREATE TABLE IF NOT EXISTS public.staff_payroll_settings (
  id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id             UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  staff_id                UUID NOT NULL REFERENCES public.team_members(id) ON DELETE CASCADE,
  base_salary             NUMERIC(10, 2) NOT NULL DEFAULT 1800.00,
  service_commission_rate NUMERIC(5, 2) NOT NULL DEFAULT 35.00,
  product_commission_rate NUMERIC(5, 2) NOT NULL DEFAULT 10.00,
  epf_enabled             BOOLEAN NOT NULL DEFAULT TRUE,
  socso_enabled           BOOLEAN NOT NULL DEFAULT TRUE,
  eis_enabled             BOOLEAN NOT NULL DEFAULT TRUE,
  bank_name               TEXT,
  bank_account_number     TEXT,
  created_at              TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT uq_staff_payroll_setting UNIQUE (business_id, staff_id)
);

ALTER TABLE public.staff_payroll_settings ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Staff payroll settings read" ON public.staff_payroll_settings;
  DROP POLICY IF EXISTS "Staff payroll settings write" ON public.staff_payroll_settings;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Staff payroll settings read"
  ON public.staff_payroll_settings FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_payroll_settings.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_payroll_settings.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.id = staff_payroll_settings.staff_id AND tm.user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Staff payroll settings write" ON public.staff_payroll_settings;
CREATE POLICY "Staff payroll settings write"
  ON public.staff_payroll_settings FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_payroll_settings.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_payroll_settings.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = staff_payroll_settings.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(staff_payroll_settings.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5.3 Monthly Payroll Runs & Digital Payslips
CREATE TABLE IF NOT EXISTS public.monthly_payrolls (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id  UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  month        INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
  year         INTEGER NOT NULL,
  total_amount NUMERIC(10, 2) NOT NULL,
  status       TEXT NOT NULL DEFAULT 'approved' CHECK (status IN ('draft', 'approved', 'paid')),
  created_at   TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_monthly_payrolls_lookup
  ON public.monthly_payrolls (business_id, year, month, created_at DESC);

ALTER TABLE public.monthly_payrolls ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Monthly payrolls read" ON public.monthly_payrolls;
  DROP POLICY IF EXISTS "Monthly payrolls write" ON public.monthly_payrolls;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

CREATE POLICY "Monthly payrolls read"
  ON public.monthly_payrolls FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = monthly_payrolls.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(monthly_payrolls.business_id) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Monthly payrolls write" ON public.monthly_payrolls;
CREATE POLICY "Monthly payrolls write"
  ON public.monthly_payrolls FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = monthly_payrolls.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(monthly_payrolls.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = monthly_payrolls.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(monthly_payrolls.business_id, ARRAY['tenant_admin', 'manager']) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );


-- =========================================================================================
-- 6. RESERVATIONS & BOOKINGS LAYER (TEMPAHAN ENGINE)
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.bookings (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id      UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id      UUID REFERENCES public.users(id) ON DELETE SET NULL,
  staff_id         UUID REFERENCES public.team_members(id) ON DELETE SET NULL,
  customer_name    TEXT NOT NULL,
  service_name     TEXT NOT NULL,
  booking_date     DATE NOT NULL,
  booking_time     VARCHAR(20) NOT NULL,
  status           VARCHAR(50) NOT NULL DEFAULT 'holding' CHECK (status IN ('holding', 'pending', 'confirmed', 'in_progress', 'completed', 'cancelled', 'disputed')),
  total_price      NUMERIC(10, 2) DEFAULT 0.00,
  pax              INTEGER NOT NULL DEFAULT 1,
  booking_metadata JSONB DEFAULT '{}'::jsonb,
  created_at       TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS staff_id UUID REFERENCES public.team_members(id) ON DELETE SET NULL;
ALTER TABLE public.bookings ADD COLUMN IF NOT EXISTS total_price NUMERIC(10, 2) DEFAULT 0.00;
DO $$ BEGIN
  ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
  ALTER TABLE public.bookings ADD CONSTRAINT bookings_status_check CHECK (status IN ('holding', 'pending', 'confirmed', 'in_progress', 'completed', 'cancelled', 'disputed'));
EXCEPTION WHEN OTHERS THEN NULL; END $$;

ALTER TABLE public.bookings ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
  DROP POLICY IF EXISTS "Users can insert booking hold" ON public.bookings;
  DROP POLICY IF EXISTS "Users can update own booking" ON public.bookings;
  DROP POLICY IF EXISTS "Business owners can view and manage their bookings" ON public.bookings;
  DROP POLICY IF EXISTS "Staff can view and manage business bookings" ON public.bookings;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- Allow public read so real-time calendar can see taken slots
DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
CREATE POLICY "Public can view bookings for slot check"
  ON public.bookings FOR SELECT USING (true);

-- Allow authenticated users to insert a hold
DROP POLICY IF EXISTS "Users can insert booking hold" ON public.bookings;
CREATE POLICY "Users can insert booking hold"
  ON public.bookings FOR INSERT TO authenticated WITH CHECK (true);

-- Customers can update/cancel their own bookings
DROP POLICY IF EXISTS "Users can update own booking" ON public.bookings;
CREATE POLICY "Users can update own booking"
  ON public.bookings FOR UPDATE TO authenticated
  USING (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id')::TEXT = auth.uid()::TEXT);

-- Business owners & active team members can manage all bookings for their business
DROP POLICY IF EXISTS "Business owners can view and manage their bookings" ON public.bookings;
CREATE POLICY "Business owners can view and manage their bookings"
  ON public.bookings FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = bookings.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(bookings.business_id) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = bookings.business_id AND b.owner_user_id = auth.uid()) OR
    public.is_active_staff_of(bookings.business_id) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );


-- =========================================================================================
-- 7. DIGITAL WALLET & FINANCE LAYER (CUSTOMER WALLET)
-- =========================================================================================

-- 7.1 Customer Digital Wallet Transactions
CREATE TABLE IF NOT EXISTS public.wallet_transactions (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  type         VARCHAR(50) NOT NULL CHECK (type IN ('topup', 'payment', 'refund', 'withdrawal', 'earning')),
  amount       DECIMAL(10, 2) NOT NULL,
  reference_id TEXT,
  created_at   TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.wallet_transactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users read own wallet transactions" ON public.wallet_transactions;
CREATE POLICY "Users read own wallet transactions"
  ON public.wallet_transactions FOR SELECT TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users insert own wallet transactions" ON public.wallet_transactions;
CREATE POLICY "Users insert own wallet transactions"
  ON public.wallet_transactions FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user_id);

-- 7.2 Customer Payment Methods (Cards, Banks, QR)
CREATE TABLE IF NOT EXISTS public.payment_methods (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  type        VARCHAR(50) NOT NULL CHECK (type IN ('card', 'bank', 'duitnow_qr')),
  is_primary  BOOLEAN DEFAULT FALSE,
  color_index INTEGER DEFAULT 0,
  holder_name VARCHAR(255),
  name        VARCHAR(255),
  details     VARCHAR(255),
  expiry      VARCHAR(10),
  created_at  TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.payment_methods ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own payment methods" ON public.payment_methods;
CREATE POLICY "Users manage own payment methods"
  ON public.payment_methods FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);


-- =========================================================================================
-- 8. PLATFORM BILLING & FEE LEDGER LAYER (ADMIN & MERCHANT)
-- =========================================================================================

-- 8.1 Platform Order Fee Tracking (Configurable % per business)
CREATE TABLE IF NOT EXISTS public.business_platform_transactions (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id          UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id          UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  order_id             UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  booking_id           UUID REFERENCES public.bookings(id) ON DELETE SET NULL,
  amount               NUMERIC NOT NULL CHECK (amount >= 0),
  currency             TEXT NOT NULL DEFAULT 'MYR',
  platform_fee_percent NUMERIC NOT NULL DEFAULT 2.0, -- Configurable (can be altered per transaction/business)
  platform_fee_amount  NUMERIC NOT NULL CHECK (platform_fee_amount >= 0),
  status               TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('pending', 'completed', 'refunded', 'failed')),
  created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.business_platform_transactions ADD COLUMN IF NOT EXISTS booking_id UUID REFERENCES public.bookings(id) ON DELETE SET NULL;
ALTER TABLE public.business_platform_transactions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Platform transactions read" ON public.business_platform_transactions;
CREATE POLICY "Platform transactions read"
  ON public.business_platform_transactions FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_platform_transactions.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 8.2 Monthly Billing Invoices
CREATE TABLE IF NOT EXISTS public.billing_invoices (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id            UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  billing_month          DATE NOT NULL,
  transaction_count      INTEGER NOT NULL DEFAULT 0,
  gross_volume           NUMERIC NOT NULL DEFAULT 0.0,
  transaction_fees_total NUMERIC NOT NULL DEFAULT 0.0,
  is_waived              BOOLEAN NOT NULL DEFAULT FALSE,
  amount_due             NUMERIC NOT NULL DEFAULT 0.0,
  status                 TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'unpaid', 'paid', 'waived', 'overdue')),
  transaction_volume     INT DEFAULT 0,
  gateway_id             TEXT,
  paid_at                TIMESTAMPTZ,
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT billing_invoices_business_month_key UNIQUE (business_id, billing_month)
);

ALTER TABLE public.billing_invoices ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ;
DO $$ BEGIN
  ALTER TABLE public.billing_invoices DROP CONSTRAINT IF EXISTS billing_invoices_status_check;
  ALTER TABLE public.billing_invoices ADD CONSTRAINT billing_invoices_status_check CHECK (status IN ('draft', 'unpaid', 'paid', 'waived', 'overdue'));
EXCEPTION WHEN OTHERS THEN NULL; END $$;

ALTER TABLE public.billing_invoices ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Invoices read and manage" ON public.billing_invoices;
CREATE POLICY "Invoices read and manage"
  ON public.billing_invoices FOR ALL TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = billing_invoices.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );


-- =========================================================================================
-- 9. REAL-TIME CHAT & MESSAGING LAYER
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.conversations (
  id                     UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  user1_id               UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  user2_id               UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  last_message           TEXT,
  last_message_sender_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  last_message_is_read   BOOLEAN DEFAULT FALSE,
  task_last_messages     JSONB DEFAULT '{}'::jsonb,
  task_unread_counts     JSONB DEFAULT '{}'::jsonb,
  updated_at             TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users view own conversations" ON public.conversations;
CREATE POLICY "Users view own conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (auth.uid() = user1_id OR auth.uid() = user2_id);

DROP POLICY IF EXISTS "Users insert own conversations" ON public.conversations;
CREATE POLICY "Users insert own conversations"
  ON public.conversations FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = user1_id OR auth.uid() = user2_id);

DROP POLICY IF EXISTS "Users update own conversations" ON public.conversations;
CREATE POLICY "Users update own conversations"
  ON public.conversations FOR UPDATE TO authenticated
  USING (auth.uid() = user1_id OR auth.uid() = user2_id);

-- Messages Table
CREATE TABLE IF NOT EXISTS public.messages (
  id               UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
  conversation_id  UUID NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id        UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  content          TEXT NOT NULL,
  image_url        TEXT,
  message_type     TEXT NOT NULL DEFAULT 'text',
  file_name        TEXT,
  file_size        INTEGER,
  reply_to_message JSONB,
  is_read          BOOLEAN DEFAULT FALSE,
  created_at       TIMESTAMPTZ DEFAULT timezone('utc'::text, now()) NOT NULL
);

ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users view messages in own conversations" ON public.messages;
CREATE POLICY "Users view messages in own conversations"
  ON public.messages FOR SELECT TO authenticated
  USING (EXISTS (SELECT 1 FROM public.conversations c WHERE c.id = messages.conversation_id AND (c.user1_id = auth.uid() OR c.user2_id = auth.uid())));

DROP POLICY IF EXISTS "Users insert messages in own conversations" ON public.messages;
CREATE POLICY "Users insert messages in own conversations"
  ON public.messages FOR INSERT TO authenticated
  WITH CHECK (auth.uid() = sender_id AND EXISTS (SELECT 1 FROM public.conversations c WHERE c.id = messages.conversation_id AND (c.user1_id = auth.uid() OR c.user2_id = auth.uid())));


-- =========================================================================================
-- 10. STORED PROCEDURES & RPC FUNCTIONS
-- =========================================================================================

-- 10.1 RPC: Wallet Top Up
CREATE OR REPLACE FUNCTION public.top_up_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  new_balance DECIMAL;
BEGIN
  UPDATE public.users 
  SET user_balance = COALESCE(user_balance, 0) + p_amount 
  WHERE id = p_user_id 
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
  VALUES (p_user_id, 'topup', p_amount, 'MANUAL_TOPUP');

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 10.2 RPC: Wallet Withdrawal
CREATE OR REPLACE FUNCTION public.withdraw_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  current_bal DECIMAL;
  new_balance DECIMAL;
BEGIN
  SELECT COALESCE(user_balance, 0) INTO current_bal 
  FROM public.users 
  WHERE id = p_user_id FOR UPDATE;
  
  IF current_bal < p_amount THEN
    RAISE EXCEPTION 'Insufficient balance. You have RM%, but RM% is required.', current_bal, p_amount;
  END IF;

  UPDATE public.users 
  SET user_balance = user_balance - p_amount 
  WHERE id = p_user_id 
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
  VALUES (p_user_id, 'withdrawal', -p_amount, 'BANK_WITHDRAWAL');

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 10.3 RPC: Update Conversation Message & Reset Unread Counts
CREATE OR REPLACE FUNCTION public.update_conversation_task_message(
  p_conversation_id UUID,
  p_sender_id UUID,
  p_message_content TEXT,
  p_gig_id UUID DEFAULT NULL
) RETURNS void AS $$
BEGIN
  UPDATE public.conversations
  SET 
    last_message = p_message_content,
    last_message_sender_id = p_sender_id,
    last_message_is_read = false,
    updated_at = NOW()
  WHERE id = p_conversation_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 10.4 RPC: Get Real Database Health Metrics (For Ngam Admin)
CREATE OR REPLACE FUNCTION public.get_db_health_metrics()
RETURNS json AS $$
DECLARE
  v_active_conn INT;
  v_max_conn INT;
  v_db_size BIGINT;
  v_cache_hit NUMERIC;
BEGIN
  SELECT count(*) INTO v_active_conn FROM pg_stat_activity WHERE state = 'active';
  SELECT setting::INT INTO v_max_conn FROM pg_settings WHERE name = 'max_connections';
  SELECT pg_database_size(current_database()) INTO v_db_size;

  SELECT 
    CASE WHEN (sum(heap_blks_hit) + sum(heap_blks_read)) > 0 
         THEN round((sum(heap_blks_hit)::numeric / (sum(heap_blks_hit) + sum(heap_blks_read))) * 100, 2)
         ELSE 99.5 
    END INTO v_cache_hit
  FROM pg_statio_user_tables;

  RETURN json_build_object(
    'active_connections', COALESCE(v_active_conn, 8),
    'max_connections', COALESCE(v_max_conn, 60),
    'db_size_bytes', COALESCE(v_db_size, 15000000),
    'cache_hit_rate', COALESCE(v_cache_hit, 99.5)
  );
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 10.5 RPC: Auto-generate Monthly Invoices for Businesses
CREATE OR REPLACE FUNCTION public.generate_monthly_invoices(target_date DATE DEFAULT CURRENT_DATE)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  start_of_target_month DATE;
  end_of_target_month DATE;
  business_record RECORD;
  total_volume INT;
  total_fee NUMERIC;
  gross_vol NUMERIC;
  invoice_is_waived BOOLEAN;
BEGIN
  start_of_target_month := date_trunc('month', target_date - INTERVAL '1 month')::DATE;
  end_of_target_month := (date_trunc('month', target_date) - INTERVAL '1 day')::DATE;

  FOR business_record IN 
    SELECT id, created_at, status, platform_fee_percent 
    FROM public.businesses 
    WHERE status != 'suspended'
  LOOP
    SELECT 
      COALESCE(SUM(platform_fee_amount), 0),
      COALESCE(SUM(amount), 0),
      COUNT(id)
    INTO total_fee, gross_vol, total_volume
    FROM public.business_platform_transactions
    WHERE business_id = business_record.id
      AND created_at >= start_of_target_month
      AND created_at < (end_of_target_month + INTERVAL '1 day');
    
    -- 1 month grace period
    invoice_is_waived := (start_of_target_month < (business_record.created_at + INTERVAL '1 month'));

    IF total_fee > 0 THEN
      INSERT INTO public.billing_invoices (
        business_id, 
        billing_month, 
        gross_volume,
        transaction_fees_total,
        amount_due, 
        status, 
        is_waived,
        transaction_volume
      ) VALUES (
        business_record.id,
        start_of_target_month,
        gross_vol,
        total_fee,
        CASE WHEN invoice_is_waived THEN 0 ELSE total_fee END,
        CASE WHEN invoice_is_waived THEN 'waived' ELSE 'unpaid' END,
        invoice_is_waived,
        total_volume
      )
      ON CONFLICT (business_id, billing_month) DO NOTHING;
    END IF;
  END LOOP;
END;
$$;


-- =========================================================================================
-- 11. STORAGE BUCKETS SETUP
-- =========================================================================================

INSERT INTO storage.buckets (id, name, public) 
VALUES 
  ('avatars', 'avatars', true),
  ('chat_images', 'chat_images', true),
  ('business-assets', 'business-assets', true)
ON CONFLICT (id) DO NOTHING;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Public View Avatars" ON storage.objects;
  DROP POLICY IF EXISTS "Auth Upload Avatars" ON storage.objects;
  DROP POLICY IF EXISTS "Public View Chat Images" ON storage.objects;
  DROP POLICY IF EXISTS "Auth Upload Chat Images" ON storage.objects;
  DROP POLICY IF EXISTS "Public View Business Assets" ON storage.objects;
  DROP POLICY IF EXISTS "Auth Upload Business Assets" ON storage.objects;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Public View Avatars" ON storage.objects;
CREATE POLICY "Public View Avatars" ON storage.objects FOR SELECT USING (bucket_id = 'avatars');
DROP POLICY IF EXISTS "Auth Upload Avatars" ON storage.objects;
CREATE POLICY "Auth Upload Avatars" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'avatars');

DROP POLICY IF EXISTS "Public View Chat Images" ON storage.objects;
CREATE POLICY "Public View Chat Images" ON storage.objects FOR SELECT USING (bucket_id = 'chat_images');
DROP POLICY IF EXISTS "Auth Upload Chat Images" ON storage.objects;
CREATE POLICY "Auth Upload Chat Images" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'chat_images');

DROP POLICY IF EXISTS "Public View Business Assets" ON storage.objects;
CREATE POLICY "Public View Business Assets" ON storage.objects FOR SELECT USING (bucket_id = 'business-assets');
DROP POLICY IF EXISTS "Auth Upload Business Assets" ON storage.objects;
CREATE POLICY "Auth Upload Business Assets" ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'business-assets');


-- =========================================================================================
-- 12. CENTRALIZED NOTIFICATIONS LAYER (NOTIFIKASI BERPUSAT)
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.notifications (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  business_id  UUID REFERENCES public.businesses(id) ON DELETE CASCADE,
  title        TEXT NOT NULL,
  message      TEXT NOT NULL,
  type         VARCHAR(50) NOT NULL DEFAULT 'tempahan' CHECK (type IN ('tempahan', 'pesanan', 'invois', 'sistem')),
  reference_id TEXT,
  is_read      BOOLEAN NOT NULL DEFAULT false,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Users can view own notifications" ON public.notifications;
  DROP POLICY IF EXISTS "Users can update own notifications" ON public.notifications;
  DROP POLICY IF EXISTS "Business owners and managers can insert notifications" ON public.notifications;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Users can view own notifications" ON public.notifications;
CREATE POLICY "Users can view own notifications"
  ON public.notifications FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can update own notifications" ON public.notifications;
CREATE POLICY "Users can update own notifications"
  ON public.notifications FOR UPDATE TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "Business owners and managers can insert notifications" ON public.notifications;
CREATE POLICY "Business owners and managers can insert notifications"
  ON public.notifications FOR INSERT TO authenticated
  WITH CHECK (
    user_id = auth.uid() OR
    (
      notifications.business_id IS NOT NULL AND (
        EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = notifications.business_id AND b.owner_user_id = auth.uid()) OR
        public.is_active_staff_of(notifications.business_id, ARRAY['tenant_admin', 'manager'])
      )
    ) OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );


-- =========================================================================================
-- 13. AUTOMATED DATABASE TRIGGERS (PLATFORM FEE & NOTIFIKASI)
-- =========================================================================================

-- 13.1 Auto-record 2% (configurable) platform fee when order is completed
CREATE OR REPLACE FUNCTION public.fn_auto_record_order_platform_fee()
RETURNS TRIGGER AS $$
DECLARE
  v_fee_percent NUMERIC := 2.0;
  v_fee_amount  NUMERIC := 0.0;
BEGIN
  IF NEW.status = 'completed' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed') THEN
    SELECT COALESCE(platform_fee_percent, 2.0)
    INTO v_fee_percent
    FROM public.businesses
    WHERE id = NEW.business_id;

    v_fee_amount := ROUND((NEW.total * (v_fee_percent / 100.0)), 2);

    IF NOT EXISTS (SELECT 1 FROM public.business_platform_transactions WHERE order_id = NEW.id) THEN
      INSERT INTO public.business_platform_transactions (
        business_id,
        customer_id,
        order_id,
        amount,
        currency,
        platform_fee_percent,
        platform_fee_amount,
        status,
        created_at
      ) VALUES (
        NEW.business_id,
        NEW.customer_id,
        NEW.id,
        NEW.total,
        'MYR',
        v_fee_percent,
        v_fee_amount,
        'completed',
        NOW()
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_order_completed_platform_fee ON public.orders;
CREATE TRIGGER trg_order_completed_platform_fee
AFTER INSERT OR UPDATE OF status ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.fn_auto_record_order_platform_fee();


-- 13.2 Auto-record platform fee when tempahan (booking) is completed
CREATE OR REPLACE FUNCTION public.fn_auto_record_booking_platform_fee()
RETURNS TRIGGER AS $$
DECLARE
  v_fee_percent   NUMERIC := 2.0;
  v_fee_amount    NUMERIC := 0.0;
  v_booking_total NUMERIC := 0.0;
BEGIN
  IF NEW.status = 'completed' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed') THEN
    IF NEW.total_price IS NOT NULL AND NEW.total_price > 0 THEN
      v_booking_total := NEW.total_price;
    ELSE
      BEGIN
        v_booking_total := COALESCE(
          REPLACE(NEW.booking_metadata->>'total_price', 'RM', '')::NUMERIC,
          0.0
        );
      EXCEPTION WHEN OTHERS THEN
        v_booking_total := 0.0;
      END;
    END IF;

    IF v_booking_total > 0 THEN
      SELECT COALESCE(platform_fee_percent, 2.0)
      INTO v_fee_percent
      FROM public.businesses
      WHERE id = NEW.business_id;

      v_fee_amount := ROUND((v_booking_total * (v_fee_percent / 100.0)), 2);

      IF NOT EXISTS (SELECT 1 FROM public.business_platform_transactions WHERE booking_id = NEW.id) THEN
        INSERT INTO public.business_platform_transactions (
          business_id,
          customer_id,
          booking_id,
          amount,
          currency,
          platform_fee_percent,
          platform_fee_amount,
          status,
          created_at
        ) VALUES (
          NEW.business_id,
          NEW.customer_id,
          NEW.id,
          v_booking_total,
          'MYR',
          v_fee_percent,
          v_fee_amount,
          'completed',
          NOW()
        );
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_booking_completed_platform_fee ON public.bookings;
CREATE TRIGGER trg_booking_completed_platform_fee
AFTER INSERT OR UPDATE OF status ON public.bookings
FOR EACH ROW
EXECUTE FUNCTION public.fn_auto_record_booking_platform_fee();


-- 13.3 Auto-notify business owner & assigned staff when new tempahan is created
CREATE OR REPLACE FUNCTION public.fn_notify_on_new_tempahan()
RETURNS TRIGGER AS $$
DECLARE
  v_owner_user_id UUID;
  v_staff_user_id UUID;
  v_notif_title   TEXT;
  v_notif_msg     TEXT;
BEGIN
  IF (NEW.status IN ('pending', 'confirmed')) AND (TG_OP = 'INSERT' OR (OLD.status = 'holding' AND NEW.status != 'holding')) THEN
    SELECT owner_user_id
    INTO v_owner_user_id
    FROM public.businesses
    WHERE id = NEW.business_id;

    v_notif_title := 'Tempahan Baru Diterima';
    v_notif_msg := 'Pelanggan ' || NEW.customer_name || ' telah membuat tempahan untuk ' || NEW.service_name || ' pada ' || TO_CHAR(NEW.booking_date, 'DD Mon YYYY') || ' (' || NEW.booking_time || ').';

    -- 1. Hantar notifikasi kepada pemilik kedai
    IF v_owner_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (
        user_id,
        business_id,
        title,
        message,
        type,
        reference_id,
        created_at
      ) VALUES (
        v_owner_user_id,
        NEW.business_id,
        v_notif_title,
        v_notif_msg,
        'tempahan',
        NEW.id::TEXT,
        NOW()
      );
    END IF;

    -- 2. Hantar notifikasi kepada staf bertugas (jika staff_id dipilih)
    IF NEW.staff_id IS NOT NULL THEN
      SELECT user_id
      INTO v_staff_user_id
      FROM public.team_members
      WHERE id = NEW.staff_id;

      IF v_staff_user_id IS NOT NULL AND v_staff_user_id != v_owner_user_id THEN
        INSERT INTO public.notifications (
          user_id,
          business_id,
          title,
          message,
          type,
          reference_id,
          created_at
        ) VALUES (
          v_staff_user_id,
          NEW.business_id,
          'Tugasan Tempahan Baru',
          'Anda telah ditugaskan untuk tempahan ' || NEW.service_name || ' bagi pelanggan ' || NEW.customer_name || ' pada ' || TO_CHAR(NEW.booking_date, 'DD Mon YYYY') || ' (' || NEW.booking_time || ').',
          'tempahan',
          NEW.id::TEXT,
          NOW()
        );
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_notify_new_tempahan ON public.bookings;
CREATE TRIGGER trg_notify_new_tempahan
AFTER INSERT OR UPDATE OF status ON public.bookings
FOR EACH ROW
EXECUTE FUNCTION public.fn_notify_on_new_tempahan();


-- 13.4 Auto-sync Billplz paid invoice (reactivate business and notify owner)
CREATE OR REPLACE FUNCTION public.fn_sync_billplz_paid_invoice()
RETURNS TRIGGER AS $$
DECLARE
  v_owner_user_id UUID;
BEGIN
  IF NEW.status = 'paid' AND (TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'paid') THEN
    IF NEW.paid_at IS NULL THEN
      NEW.paid_at := NOW();
    END IF;

    -- Aktifkan semula bisnes jika sebelum ini suspended kerana invois tertunggak
    UPDATE public.businesses
    SET status = 'active'
    WHERE id = NEW.business_id AND status = 'suspended';

    -- Beri notifikasi kepada pemilik bisnes
    SELECT owner_user_id INTO v_owner_user_id
    FROM public.businesses
    WHERE id = NEW.business_id;

    IF v_owner_user_id IS NOT NULL THEN
      INSERT INTO public.notifications (
        user_id,
        business_id,
        title,
        message,
        type,
        reference_id,
        created_at
      ) VALUES (
        v_owner_user_id,
        NEW.business_id,
        'Invois Billplz Disahkan',
        'Bayaran invois yuran platform anda sebanyak RM ' || ROUND(NEW.amount_due, 2) || ' telah disahkan. Akaun bisnes anda aktif sepenuhnya.',
        'invois',
        NEW.id::TEXT,
        NOW()
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_billplz_invoice_paid ON public.billing_invoices;
CREATE TRIGGER trg_billplz_invoice_paid
BEFORE INSERT OR UPDATE OF status ON public.billing_invoices
FOR EACH ROW
EXECUTE FUNCTION public.fn_sync_billplz_paid_invoice();


-- =========================================================================================
-- 14. REALTIME PUBLICATIONS
-- =========================================================================================

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'conversations') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.conversations;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'messages') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.messages;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'businesses') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.businesses;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'business_products') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.business_products;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'bookings') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'orders') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'billing_invoices') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.billing_invoices;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'notifications') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'queue_tickets') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.queue_tickets;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'loyalty_programs') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.loyalty_programs;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'customer_loyalty_cards') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.customer_loyalty_cards;
  END IF;
END $$;

-- <<< END: Ngam/supabase/migrations/ngam_database.sql >>>


-- >>> START: Ngam_Admin/supabase/migrations/20260823_create_billing_schema.sql <<<
-- =============================================================================
-- Migration: 20260823_create_billing_schema.sql
-- Purpose:   Creates the transactions and billing_invoices tables for a pure
--            transaction-percentage-based pricing model.
-- =============================================================================

-- 1. Create Transactions Table
CREATE TABLE IF NOT EXISTS public.transactions (
  id                    UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id           UUID        NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id           UUID        REFERENCES auth.users(id) ON DELETE SET NULL,
  amount                NUMERIC     NOT NULL CHECK (amount >= 0),
  currency              TEXT        NOT NULL DEFAULT 'MYR',
  platform_fee_percent  NUMERIC     NOT NULL DEFAULT 2.0, -- e.g., 2% fee
  platform_fee_amount   NUMERIC     NOT NULL CHECK (platform_fee_amount >= 0),
  status                TEXT        NOT NULL DEFAULT 'completed' CHECK (status IN ('pending', 'completed', 'refunded', 'failed')),
  created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Create Billing Invoices Table
CREATE TABLE IF NOT EXISTS public.billing_invoices (
  id                       UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id              UUID        NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  billing_month            DATE        NOT NULL, -- Stored as the 1st of the month (e.g., '2026-08-01')
  transaction_count        INTEGER     NOT NULL DEFAULT 0,
  gross_volume             NUMERIC     NOT NULL DEFAULT 0.0,
  transaction_fees_total   NUMERIC     NOT NULL DEFAULT 0.0,
  is_waived                BOOLEAN     NOT NULL DEFAULT FALSE, -- True if within the 1-month grace period
  amount_due               NUMERIC     NOT NULL DEFAULT 0.0, -- This is 0.0 if is_waived is true
  status                   TEXT        NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'unpaid', 'paid', 'waived')),
  created_at               TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 3. Enable RLS
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.billing_invoices ENABLE ROW LEVEL SECURITY;

-- 4. RLS for Transactions
-- Owners can read their own transactions
DROP POLICY IF EXISTS "owners_read_own_transactions" ON public.transactions;
CREATE POLICY "owners_read_own_transactions" ON public.transactions
  FOR SELECT USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = transactions.business_id AND b.owner_user_id = auth.uid())
  );

-- Customers can read their own transactions
DROP POLICY IF EXISTS "customers_read_own_transactions" ON public.transactions;
CREATE POLICY "customers_read_own_transactions" ON public.transactions
  FOR SELECT USING (auth.uid() = customer_id);

-- Super Admins can see all transactions
DROP POLICY IF EXISTS "super_admins_all_transactions" ON public.transactions;
CREATE POLICY "super_admins_all_transactions" ON public.transactions
  FOR ALL USING (
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5. RLS for Billing Invoices
-- Owners can read their own invoices
DROP POLICY IF EXISTS "owners_read_own_invoices" ON public.billing_invoices;
CREATE POLICY "owners_read_own_invoices" ON public.billing_invoices
  FOR SELECT USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = billing_invoices.business_id AND b.owner_user_id = auth.uid())
  );

-- Super Admins can see all invoices
DROP POLICY IF EXISTS "super_admins_all_invoices" ON public.billing_invoices;
CREATE POLICY "super_admins_all_invoices" ON public.billing_invoices
  FOR ALL USING (
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 6. Helper Function: Calculate if business is in grace period
-- Returns true if the business was created less than exactly 1 month ago.
-- PostgreSQL automatically handles 28/29/30/31 day months cleanly with '1 month' intervals!
CREATE OR REPLACE FUNCTION public.is_business_in_grace_period(p_business_id UUID)
RETURNS BOOLEAN AS $$
DECLARE
  v_created_at TIMESTAMPTZ;
BEGIN
  SELECT created_at INTO v_created_at FROM public.businesses WHERE id = p_business_id;
  RETURN NOW() < (v_created_at + INTERVAL '1 month');
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
-- <<< END: Ngam_Admin/supabase/migrations/20260823_create_billing_schema.sql >>>


-- >>> START: Ngam/supabase/migrations/add_orders_payment_method.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: ORDER PAYMENT METHODS & MULTI-CHANNEL COMMERCE ENGINE
-- Menyokong kaedah bayaran pesanan (Cash, Splits) & pelbagai saluran (Online, Table, Pre-Order, POS)
-- =========================================================================================

-- 1. Tambah kolum payment_method dan payment_splits pada jadual orders jika belum wujud
ALTER TABLE public.orders 
  ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'cash',
  ADD COLUMN IF NOT EXISTS payment_splits JSONB DEFAULT '[]'::jsonb;

-- 2. Kemas kini kekangan CHECK source supaya menyokong semua saluran pesanan ekosistem Ngam
DO $$
BEGIN
  -- Gugurkan kekangan CHECK sedia ada jika terlalu terhad
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_source_check;
  
  -- Tambah kekangan CHECK fleksibel (pos, online, table, pre_order, takeaway)
  ALTER TABLE public.orders 
    ADD CONSTRAINT orders_source_check 
    CHECK (source IN ('pos', 'online', 'table', 'pre_order', 'takeaway'));
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END $$;

-- 3. Muat semula PostgREST schema cache untuk pengemaskinian serta-merta
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/add_orders_payment_method.sql >>>


-- >>> START: Ngam_Business/create_audit_logs.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - AUDIT LOGS & TAMPER-RESISTANT ACTIVITY TRAIL
-- Tarikh: 2026-10-19
-- =========================================================================================

-- 1. Bina jadual audit_logs
CREATE TABLE IF NOT EXISTS public.audit_logs (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id   UUID REFERENCES public.businesses(id) ON DELETE CASCADE,
  actor_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  actor_name    TEXT NOT NULL DEFAULT 'System',
  actor_email   TEXT,
  actor_role    TEXT NOT NULL DEFAULT 'staff',
  action        TEXT NOT NULL, -- cth: 'VOID_ORDER', 'PRICE_CHANGE', 'CASH_DRAWER_OPEN', 'MFA_ENABLED', 'MFA_DISABLED', 'STAFF_ROLE_CHANGE'
  severity      TEXT NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warning', 'critical')),
  target_type   TEXT, -- cth: 'order', 'product', 'staff', 'settings', 'auth', 'cash_drawer'
  target_id     TEXT,
  description   TEXT NOT NULL,
  metadata      JSONB DEFAULT '{}'::jsonb,
  ip_address    TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Indexes untuk carian pantas
CREATE INDEX IF NOT EXISTS idx_audit_logs_business_id ON public.audit_logs(business_id);
CREATE INDEX IF NOT EXISTS idx_audit_logs_created_at ON public.audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_audit_logs_action ON public.audit_logs(action);
CREATE INDEX IF NOT EXISTS idx_audit_logs_severity ON public.audit_logs(severity);

-- 3. Aktifkan Row Level Security (RLS)
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- 4. Polisi RLS - BACA (SELECT): Pemilik kedai, Pengurus, & Super Admin sahaja
DROP POLICY IF EXISTS "Audit logs select policy" ON public.audit_logs;
CREATE POLICY "Audit logs select policy"
  ON public.audit_logs FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = audit_logs.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = audit_logs.business_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5. Polisi RLS - CIPTA (INSERT): Sebarang staf sah boleh merekod log audit
DROP POLICY IF EXISTS "Audit logs insert policy" ON public.audit_logs;
CREATE POLICY "Audit logs insert policy"
  ON public.audit_logs FOR INSERT TO authenticated
  WITH CHECK (
    actor_user_id = auth.uid() AND (
      EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = audit_logs.business_id AND b.owner_user_id = auth.uid()) OR
      EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = audit_logs.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
      EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
    )
  );

-- 6. KESELAMATAN KETAT (IMMUTABILITY):
-- Tiada sebarang polisi UPDATE atau DELETE dibenarkan!
-- Ini menghalang sesiapa (termasuk staf dalaman atau pengurus) daripada mengubah atau memadam sejarah audit (tamper-proof).
-- <<< END: Ngam_Business/create_audit_logs.sql >>>


-- >>> START: Ngam_Business/create_feed_posts.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - FEED POSTS TABLE & RLS POLICIES (FASA 1: BASE ENGINE)
-- Digunakan oleh:
-- 1. Ngam Business (Pusat Cipta, Sunting, Pin & Analitik Post Peniaga)
-- 2. Ngam Consumer App (CustomerFeedScreen - Live TikTok / Reels feed pengguna)
-- =========================================================================================

-- 1. Cipta Jadual feed_posts jika belum wujud
CREATE TABLE IF NOT EXISTS public.feed_posts (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  title           TEXT NOT NULL,
  caption         TEXT,
  media_url       TEXT NOT NULL,
  media_type      TEXT NOT NULL DEFAULT 'image' CHECK (media_type IN ('image', 'video')),
  category        TEXT, -- cth: 'barber', 'carwash', 'cafe', 'workshop', 'retail', 'services'
  service_tag     TEXT, -- cth: '✂️ Potong + Cuci • RM35 · Buka Hingga 10:00 PM'
  cta_type        TEXT NOT NULL DEFAULT 'queue' CHECK (cta_type IN ('queue', 'booking', 'menu', 'whatsapp', 'general')),
  cta_text        TEXT NOT NULL DEFAULT '⚡ AMBIL GILIRAN',
  status          TEXT NOT NULL DEFAULT 'published' CHECK (status IN ('published', 'draft', 'archived')),
  is_pinned       BOOLEAN NOT NULL DEFAULT false,
  likes_count     INTEGER NOT NULL DEFAULT 0,
  comments_count  INTEGER NOT NULL DEFAULT 0,
  shares_count    INTEGER NOT NULL DEFAULT 0,
  views_count     INTEGER NOT NULL DEFAULT 0,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Index untuk carian pantas & penapisan prestasi tinggi
CREATE INDEX IF NOT EXISTS idx_feed_posts_business_id ON public.feed_posts(business_id);
CREATE INDEX IF NOT EXISTS idx_feed_posts_status ON public.feed_posts(status);
CREATE INDEX IF NOT EXISTS idx_feed_posts_created_at ON public.feed_posts(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feed_posts_category ON public.feed_posts(category);
CREATE INDEX IF NOT EXISTS idx_feed_posts_pinned ON public.feed_posts(is_pinned);

-- 3. Aktifkan Row Level Security (RLS)
ALTER TABLE public.feed_posts ENABLE ROW LEVEL SECURITY;

-- 4. Polisi RLS (Row Level Security)
-- A. Polisi BACA (SELECT):
-- Awam & Pelanggan (anon & authenticated) boleh membaca pos bertaraf 'published'
DROP POLICY IF EXISTS "Feed posts select policy" ON public.feed_posts;
DROP POLICY IF EXISTS "Feed posts public read published" ON public.feed_posts;
DROP POLICY IF EXISTS "Feed posts owner read own" ON public.feed_posts;

-- Polisi 1: Awam (Anon & Customer) boleh baca pos bertaraf 'published' terus tanpa sekatan
CREATE POLICY "Feed posts public read published"
  ON public.feed_posts FOR SELECT
  USING (status = 'published');

-- Polisi 2: Peniaga & staf kedai boleh baca semua pos kedai sendiri (termasuk draft & unlisted)
DROP POLICY IF EXISTS "Feed posts owner read own" ON public.feed_posts;
CREATE POLICY "Feed posts owner read own"
  ON public.feed_posts FOR SELECT TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- B. Polisi CIPTA (INSERT):
-- Hanya pemilik kedai atau staf aktif
DROP POLICY IF EXISTS "Feed posts insert policy" ON public.feed_posts;
CREATE POLICY "Feed posts insert policy"
  ON public.feed_posts FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- C. Polisi KEMASKINI (UPDATE):
DROP POLICY IF EXISTS "Feed posts update policy" ON public.feed_posts;
CREATE POLICY "Feed posts update policy"
  ON public.feed_posts FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- D. Polisi PADAM (DELETE):
DROP POLICY IF EXISTS "Feed posts delete policy" ON public.feed_posts;
CREATE POLICY "Feed posts delete policy"
  ON public.feed_posts FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = feed_posts.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = feed_posts.business_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 5. Pastikan Kolum Sokongan Wujud pada Jadual businesses jika belum ada
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS business_handle TEXT;
ALTER TABLE public.businesses ADD COLUMN IF NOT EXISTS business_logo_url TEXT;

-- Kemaskini business_handle automatik untuk kedai sedia ada jika masih kosong
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'businesses' AND column_name = 'business_handle') THEN
    UPDATE public.businesses
    SET business_handle = LOWER(REGEXP_REPLACE(business_name, '[^a-zA-Z0-9]+', '', 'g'))
    WHERE business_handle IS NULL OR business_handle = '';
  END IF;
END $$;

-- 6. Kebenaran Akses SQL (Permissions)
GRANT SELECT ON public.feed_posts TO anon, authenticated;
GRANT ALL ON public.feed_posts TO authenticated;
GRANT ALL ON public.feed_posts TO service_role;

-- Beri kebenaran SELECT pada jadual businesses untuk pelawat awam & pelanggan suapan
GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;

-- 7. Fungsi RPC Selamat untuk Kiraan Tontonan & Sukaan (Views & Likes Increment)
CREATE OR REPLACE FUNCTION public.increment_feed_post_views(p_post_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  UPDATE public.feed_posts
  SET views_count = views_count + 1
  WHERE id = p_post_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.increment_feed_post_views(UUID) TO anon, authenticated;

DROP FUNCTION IF EXISTS public.toggle_feed_post_like(UUID, BOOLEAN);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_like(p_post_id UUID, p_increment BOOLEAN)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF p_increment THEN
    UPDATE public.feed_posts
    SET likes_count = likes_count + 1
    WHERE id = p_post_id;
  ELSE
    UPDATE public.feed_posts
    SET likes_count = GREATEST(0, likes_count - 1)
    WHERE id = p_post_id;
  END IF;
END;
$$;

GRANT EXECUTE ON FUNCTION public.toggle_feed_post_like(UUID, BOOLEAN) TO anon, authenticated;

-- 8. Masukkan Sampel Pos Permulaan secara Automatik jika ada kedai
DO $$
DECLARE
  v_biz_id UUID;
BEGIN
  SELECT id INTO v_biz_id FROM public.businesses LIMIT 1;
  
  IF v_biz_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.feed_posts WHERE business_id = v_biz_id) THEN
    INSERT INTO public.feed_posts (
      business_id, title, caption, media_url, media_type, category, service_tag, cta_type, cta_text, status, is_pinned, likes_count, comments_count, views_count
    ) VALUES 
    (
      v_biz_id,
      'Low Taper Fade + Beard Sculpting 🔥',
      'Hasil sentuhan kemas petang ini. Slot walk-in & nombor giliran dibuka sekarang! #barber #ngam #taperfade',
      'https://images.unsplash.com/photo-1503951914875-452162b0f3f1?q=80&w=800',
      'image',
      'barber',
      '✂️ Potong + Cuci • RM35 · Buka Hingga 10:00 PM',
      'queue',
      '⚡ AMBIL GILIRAN (1 MENUNGGU)',
      'published',
      true,
      142,
      19,
      1280
    ),
    (
      v_biz_id,
      'Cermin Kereta Bersinar Bak Kristal ✨',
      'Pakej Nano Wax Coating + Interior Steam Wash promosi khas pertengahan bulan. Hilangkan watermark! #detailing #carwash',
      'https://images.unsplash.com/photo-1520340356584-f9917d1eea6f?q=80&w=800',
      'image',
      'carwash',
      '🚗 Nano Coating • RM45 · 3 Bay Aktif',
      'queue',
      '🚗 MASUK TERUS (0 MENUNGGU)',
      'published',
      false,
      89,
      8,
      940
    ),
    (
      v_biz_id,
      'Iced Salted Caramel Butter Pecan Latte ☕',
      'Port santai lepak sambil nikmati hidangan panas. Ada plug & WiFi laju! #ngamcafe #kopiroti',
      'https://images.unsplash.com/photo-1501339847302-ac426a4a7cbb?q=80&w=800',
      'image',
      'cafe',
      '☕ Menu Baru Musim Ini • RM14 · Meja Santai',
      'menu',
      '☕ PESAN QR / TEMPAH MEJA',
      'published',
      false,
      234,
      42,
      2100
    );
  END IF;
END $$;
-- <<< END: Ngam_Business/create_feed_posts.sql >>>


-- >>> START: Ngam_Business/create_feed_comments.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - FEED COMMENTS TABLE & RLS POLICIES
-- Digunakan oleh:
-- 1. Ngam (CustomerFeedScreen - Komen Live gaya TikTok)
-- 2. Ngam Business (FeedManagementPage - Paparan dan balasan komen pelanggan)
-- =========================================================================================

-- 1. Cipta Jadual feed_comments jika belum wujud
CREATE TABLE IF NOT EXISTS public.feed_comments (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id         UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_name       TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  user_avatar     TEXT,
  comment_text    TEXT NOT NULL,
  likes_count     INTEGER NOT NULL DEFAULT 0,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Index untuk carian pantas mengikut pos dan masa
CREATE INDEX IF NOT EXISTS idx_feed_comments_post_id ON public.feed_comments(post_id);
CREATE INDEX IF NOT EXISTS idx_feed_comments_created_at ON public.feed_comments(created_at DESC);

-- 3. Aktifkan RLS
ALTER TABLE public.feed_comments ENABLE ROW LEVEL SECURITY;

-- 4. Polisi RLS (Row Level Security)
-- A. Polisi BACA (SELECT): Semua pengguna boleh baca komen pada pos
DROP POLICY IF EXISTS "Feed comments select policy" ON public.feed_comments;
CREATE POLICY "Feed comments select policy"
  ON public.feed_comments FOR SELECT
  USING (true);

-- B. Polisi CIPTA (INSERT): Sesiapa sahaja (anon & authenticated) boleh komen
DROP POLICY IF EXISTS "Feed comments insert policy" ON public.feed_comments;
CREATE POLICY "Feed comments insert policy"
  ON public.feed_comments FOR INSERT
  WITH CHECK (true);

-- C. Polisi PADAM (DELETE): Pemilik komen atau peniaga pemilik pos boleh padam
DROP POLICY IF EXISTS "Feed comments delete policy" ON public.feed_comments;
CREATE POLICY "Feed comments delete policy"
  ON public.feed_comments FOR DELETE
  USING (
    (auth.uid() IS NOT NULL AND user_id = auth.uid()) OR
    EXISTS (
      SELECT 1 FROM public.feed_posts fp
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fp.id = feed_comments.post_id AND (
        b.owner_user_id = auth.uid() OR
        EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = b.id AND tm.user_id = auth.uid() AND tm.status = 'active')
      )
    )
  );

-- 5. Kebenaran Akses SQL (Permissions)
GRANT SELECT, INSERT ON public.feed_comments TO anon, authenticated;
GRANT ALL ON public.feed_comments TO authenticated;
GRANT ALL ON public.feed_comments TO service_role;

-- 6. Trigger automatik untuk kemas kini comments_count pada feed_posts
CREATE OR REPLACE FUNCTION public.handle_feed_comment_counter()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    UPDATE public.feed_posts
    SET comments_count = comments_count + 1
    WHERE id = NEW.post_id;
    RETURN NEW;
  ELSIF TG_OP = 'DELETE' THEN
    UPDATE public.feed_posts
    SET comments_count = GREATEST(0, comments_count - 1)
    WHERE id = OLD.post_id;
    RETURN OLD;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_comment_counter ON public.feed_comments;
CREATE TRIGGER trg_feed_comment_counter
  AFTER INSERT OR DELETE ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_feed_comment_counter();
-- <<< END: Ngam_Business/create_feed_comments.sql >>>


-- >>> START: Ngam_Business/create_lookup_account_by_phone.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - ACCOUNT LOOKUP & RECOVERY BY PHONE NUMBER
-- Fungsi: Membolehkan pengguna & peniaga yang terlupa emel mencari akaun menggunakan
--         nombor telefon dan menerima pautan reset kata laluan secara percuma ke emel berdaftar.
-- Digunakan oleh:
-- 1. Ngam Business (Merchant App)
-- 2. Ngam (Consumer / Customer App)
-- =========================================================================================

CREATE OR REPLACE FUNCTION public.lookup_account_by_phone(phone_input TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  clean_phone TEXT;
  found_user RECORD;
  found_business RECORD;
  target_email TEXT;
  masked_email TEXT;
  user_name_val TEXT;
  user_part TEXT;
  domain_part TEXT;
  masked_user TEXT;
BEGIN
  IF phone_input IS NULL OR trim(phone_input) = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Sila masukkan nombor telefon yang sah.'
    );
  END IF;

  -- 1. Bersihkan nombor telefon (hanya simpan digit)
  clean_phone := regexp_replace(phone_input, '[^0-9]', '', 'g');

  -- Buang awalan negara 60 atau 0 untuk standardisasi padanan tempatan
  IF clean_phone LIKE '60%' THEN
    clean_phone := substring(clean_phone from 3);
  END IF;
  IF clean_phone LIKE '0%' THEN
    clean_phone := substring(clean_phone from 2);
  END IF;

  IF length(clean_phone) < 7 THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Nombor telefon terlalu pendek.'
    );
  END IF;

  -- 2. Cari dalam public.users (Pelanggan & Staf/Peniaga)
  SELECT u.id, u.user_email, u.user_name, u.role
  INTO found_user
  FROM public.users u
  WHERE u.user_email IS NOT NULL 
    AND u.user_email <> ''
    AND (
      regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
      OR regexp_replace(COALESCE(u.user_phone, ''), '[^0-9]', '', 'g') = clean_phone
    )
  LIMIT 1;

  IF found_user.user_email IS NOT NULL AND found_user.user_email <> '' THEN
    target_email := found_user.user_email;
    user_name_val := found_user.user_name;
  ELSE
    -- 3. Cari dalam public.businesses (Peniaga / Kedai)
    SELECT b.business_email, b.business_name, au.email as owner_auth_email
    INTO found_business
    FROM public.businesses b
    LEFT JOIN auth.users au ON au.id = b.owner_user_id
    WHERE regexp_replace(COALESCE(b.business_phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
       OR regexp_replace(COALESCE(b.business_phone, ''), '[^0-9]', '', 'g') = clean_phone
    LIMIT 1;

    IF found_business.owner_auth_email IS NOT NULL AND found_business.owner_auth_email <> '' THEN
      target_email := found_business.owner_auth_email;
      user_name_val := found_business.business_name;
    ELSIF found_business.business_email IS NOT NULL AND found_business.business_email <> '' THEN
      target_email := found_business.business_email;
      user_name_val := found_business.business_name;
    END IF;
  END IF;

  -- 4. Semak auth.users secara terus jika masih belum ditemui
  IF target_email IS NULL THEN
    SELECT au.email
    INTO target_email
    FROM auth.users au
    WHERE regexp_replace(COALESCE(au.phone, ''), '[^0-9]', '', 'g') LIKE '%' || clean_phone
    LIMIT 1;
  END IF;

  -- Jika tiada rekod dijumpai
  IF target_email IS NULL OR target_email = '' THEN
    RETURN jsonb_build_object(
      'success', false,
      'message', 'Tiada akaun dijumpai untuk nombor telefon tersebut.'
    );
  END IF;

  -- 5. Topengkan alamat emel (Masking) untuk keselamatan privasi pengguna
  -- Contoh: ausirfan06@gmail.com -> au*****06@gmail.com
  user_part := split_part(target_email, '@', 1);
  domain_part := split_part(target_email, '@', 2);

  IF length(user_part) <= 2 THEN
    masked_user := substring(user_part from 1 for 1) || '***';
  ELSIF length(user_part) <= 4 THEN
    masked_user := substring(user_part from 1 for 1) || '***' || substring(user_part from length(user_part) for 1);
  ELSE
    masked_user := substring(user_part from 1 for 2) || '*****' || substring(user_part from length(user_part) - 1 for 2);
  END IF;

  masked_email := masked_user || '@' || domain_part;

  RETURN jsonb_build_object(
    'success', true,
    'email', target_email,
    'masked_email', masked_email,
    'name', COALESCE(user_name_val, 'Pengguna Ngam')
  );
END;
$$;

-- Berikan kebenaran laksana kepada pengguna awam (anon) & berdaftar (authenticated)
GRANT EXECUTE ON FUNCTION public.lookup_account_by_phone(TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/create_lookup_account_by_phone.sql >>>


-- >>> START: Ngam_Business/create_vouchers_table.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - E-COMMERCE VOUCHER & PROMOTIONS SYSTEM
-- Modul: Sistem Baucar Promosi Standard E-Commerce (Shopee/Lazada/Shopify Grade)
-- Ciri-ciri:
-- 1. Diskaun Peratus (%) atau Nilai Tetap (RM)
-- 2. Had Maksimum Diskaun (Max Discount Capping cth: 10% capped at RM15)
-- 3. Syarat Belanja Minimum (Min Spend)
-- 4. Had Kuota Keseluruhan (Total Usage Limit)
-- 5. Had Penebusan Setiap Pelanggan (Usage Limit Per User)
-- 6. Tempoh Sah Lengkap (Tarikh & Masa Mula serta Tarikh Luput)
-- 7. Kelayakan Sasaran Pelanggan (Semua, Pelanggan Baru, Ahli VIP)
-- 8. Pengesanan Penggunaan & Rekod Audit (Voucher Usages Trail)
-- =========================================================================================

-- 1. Jadual Utama Baucar (vouchers)
CREATE TABLE IF NOT EXISTS public.vouchers (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id           UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  code                  TEXT NOT NULL,
  title                 TEXT NOT NULL,
  description           TEXT,
  discount_type         TEXT NOT NULL CHECK (discount_type IN ('percentage', 'fixed_amount')),
  discount_value        NUMERIC(10, 2) NOT NULL CHECK (discount_value > 0),
  max_discount_amount   NUMERIC(10, 2), -- Had siling diskaun untuk jenis peratus
  min_spend             NUMERIC(10, 2) NOT NULL DEFAULT 0.00 CHECK (min_spend >= 0),
  total_usage_limit     INTEGER, -- NULL = kuota tanpa had
  usage_limit_per_user  INTEGER NOT NULL DEFAULT 1 CHECK (usage_limit_per_user >= 1),
  times_used            INTEGER NOT NULL DEFAULT 0 CHECK (times_used >= 0),
  start_date            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  end_date              TIMESTAMPTZ, -- NULL = tiada tarikh luput
  applicable_scope      TEXT NOT NULL DEFAULT 'all' CHECK (applicable_scope IN ('all', 'category', 'specific_products')),
  applicable_ids        JSONB DEFAULT '[]'::jsonb,
  customer_eligibility  TEXT NOT NULL DEFAULT 'all' CHECK (customer_eligibility IN ('all', 'new_customers', 'members_only')),
  is_active             BOOLEAN NOT NULL DEFAULT true,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_business_voucher_code UNIQUE (business_id, code)
);

-- 2. Jadual Rekod Penggunaan Baucar (voucher_usages)
CREATE TABLE IF NOT EXISTS public.voucher_usages (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  voucher_id      UUID NOT NULL REFERENCES public.vouchers(id) ON DELETE CASCADE,
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  order_id        UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  discount_amount NUMERIC(10, 2) NOT NULL CHECK (discount_amount >= 0),
  order_subtotal  NUMERIC(10, 2) NOT NULL CHECK (order_subtotal >= 0),
  customer_phone  TEXT,
  used_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Index untuk carian pantas & prestasi tinggi
CREATE INDEX IF NOT EXISTS idx_vouchers_business_id ON public.vouchers(business_id);
CREATE INDEX IF NOT EXISTS idx_vouchers_code ON public.vouchers(code);
CREATE INDEX IF NOT EXISTS idx_vouchers_is_active ON public.vouchers(is_active);
CREATE INDEX IF NOT EXISTS idx_vouchers_dates ON public.vouchers(start_date, end_date);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_voucher_id ON public.voucher_usages(voucher_id);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_user_id ON public.voucher_usages(user_id);
CREATE INDEX IF NOT EXISTS idx_voucher_usages_business_id ON public.voucher_usages(business_id);

-- 3. Row Level Security (RLS)
ALTER TABLE public.vouchers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.voucher_usages ENABLE ROW LEVEL SECURITY;

-- Polisi SELECT Vouchers:
DROP POLICY IF EXISTS "Vouchers select policy" ON public.vouchers;
CREATE POLICY "Vouchers select policy"
  ON public.vouchers FOR SELECT
  USING (
    (is_active = true AND NOW() >= start_date AND (end_date IS NULL OR NOW() <= end_date))
    OR (
      auth.uid() IS NOT NULL AND (
        EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
        EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
        EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
      )
    )
  );

-- Polisi INSERT Vouchers:
DROP POLICY IF EXISTS "Vouchers insert policy" ON public.vouchers;
CREATE POLICY "Vouchers insert policy"
  ON public.vouchers FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi UPDATE Vouchers:
DROP POLICY IF EXISTS "Vouchers update policy" ON public.vouchers;
CREATE POLICY "Vouchers update policy"
  ON public.vouchers FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi DELETE Vouchers:
DROP POLICY IF EXISTS "Vouchers delete policy" ON public.vouchers;
CREATE POLICY "Vouchers delete policy"
  ON public.vouchers FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = vouchers.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = vouchers.business_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- Polisi Voucher Usages:
DROP POLICY IF EXISTS "Voucher usages select policy" ON public.voucher_usages;
CREATE POLICY "Voucher usages select policy"
  ON public.voucher_usages FOR SELECT
  USING (
    auth.uid() = user_id OR
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = voucher_usages.business_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = voucher_usages.business_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

DROP POLICY IF EXISTS "Voucher usages insert policy" ON public.voucher_usages;
CREATE POLICY "Voucher usages insert policy"
  ON public.voucher_usages FOR INSERT
  WITH CHECK (true);

-- 4. Hak Akses (Table Grants) - WAJIB untuk PostgREST Supabase
-- Menghalang ralat PostgrestException 42501 (permission denied for table vouchers)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.voucher_usages TO authenticated;
GRANT SELECT, INSERT ON public.voucher_usages TO anon;
GRANT ALL ON public.voucher_usages TO service_role;

GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;
GRANT SELECT ON public.user_roles TO authenticated;

-- 5. Fungsi Validasi & Pengiraan Baucar Standard E-Commerce (RPC)
CREATE OR REPLACE FUNCTION public.validate_voucher_discount(
  p_business_id   UUID,
  p_code          TEXT,
  p_subtotal      NUMERIC,
  p_user_id       UUID DEFAULT NULL,
  p_customer_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INTEGER := 0;
  v_discount NUMERIC := 0;
  v_raw_discount NUMERIC := 0;
BEGIN
  -- Cari baucar berdasarkan business_id dan kod (case-insensitive)
  SELECT *
  INTO v_voucher
  FROM public.vouchers
  WHERE business_id = p_business_id
    AND UPPER(code) = UPPER(trim(p_code))
  LIMIT 1;

  IF v_voucher.id IS NULL THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Kod baucar tidak sah atau tidak wujud.'
    );
  END IF;

  -- 1. Semakan Status Aktif
  IF NOT v_voucher.is_active THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini telah dinyahaktifkan.'
    );
  END IF;

  -- 2. Semakan Tarikh Mula
  IF NOW() < v_voucher.start_date THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini belum bermula lagi.'
    );
  END IF;

  -- 3. Semakan Tarikh Luput
  IF v_voucher.end_date IS NOT NULL AND NOW() > v_voucher.end_date THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Baucar ini telah tamat tempoh.'
    );
  END IF;

  -- 4. Semakan Kuota Keseluruhan
  IF v_voucher.total_usage_limit IS NOT NULL AND v_voucher.times_used >= v_voucher.total_usage_limit THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Semua kuota baucar ini telah habis ditebus.'
    );
  END IF;

  -- 5. Semakan Belanja Minimum
  IF p_subtotal < v_voucher.min_spend THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', format('Belanja minimum RM %s diperlukan untuk menebus baucar ini.', to_char(v_voucher.min_spend, 'FM999,990.00'))
    );
  END IF;

  -- 6. Semakan Had Guna Setiap Pelanggan
  IF p_user_id IS NOT NULL OR p_customer_phone IS NOT NULL THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages
    WHERE voucher_id = v_voucher.id
      AND (
        (p_user_id IS NOT NULL AND user_id = p_user_id) OR
        (p_customer_phone IS NOT NULL AND customer_phone = p_customer_phone)
      );

    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RETURN jsonb_build_object(
        'valid', false,
        'message', format('Anda telah mencapai had penebusan (%s kali) untuk baucar ini.', v_voucher.usage_limit_per_user)
      );
    END IF;
  END IF;

  -- 7. Pengiraan Diskaun E-Commerce
  IF v_voucher.discount_type = 'percentage' THEN
    v_raw_discount := (p_subtotal * (v_voucher.discount_value / 100.0));
    IF v_voucher.max_discount_amount IS NOT NULL AND v_voucher.max_discount_amount > 0 THEN
      v_discount := LEAST(v_raw_discount, v_voucher.max_discount_amount);
    ELSE
      v_discount := v_raw_discount;
    END IF;
  ELSIF v_voucher.discount_type = 'fixed_amount' THEN
    v_discount := LEAST(v_voucher.discount_value, p_subtotal);
  END IF;

  -- Pastikan diskaun tidak melebihi subtotal
  v_discount := LEAST(v_discount, p_subtotal);

  RETURN jsonb_build_object(
    'valid', true,
    'voucher_id', v_voucher.id,
    'code', v_voucher.code,
    'title', v_voucher.title,
    'discount_type', v_voucher.discount_type,
    'discount_value', v_voucher.discount_value,
    'max_discount_amount', v_voucher.max_discount_amount,
    'discount_amount', ROUND(v_discount, 2),
    'final_total', ROUND(p_subtotal - v_discount, 2),
    'message', format('Baucar %s berjaya ditebus! Jimat RM %s', v_voucher.code, to_char(v_discount, 'FM999,990.00'))
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/create_vouchers_table.sql >>>


-- >>> START: Ngam_Business/update_vouchers_support_rewards.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM - EXTEND VOUCHERS TABLE FOR REWARDS & ADVANCED PROMOTIONS
-- =========================================================================================

-- 1. Buka kekangan CHECK discount_type untuk menyokong ganjaran percuma & promosi lanjutan
ALTER TABLE public.vouchers DROP CONSTRAINT IF EXISTS vouchers_discount_type_check;
ALTER TABLE public.vouchers ADD CONSTRAINT vouchers_discount_type_check 
  CHECK (discount_type IN ('percentage', 'fixed_amount', 'free_item', 'buy_x_get_y', 'points_multiplier', 'free_shipping'));

-- 2. Tambah lajur pilihan untuk nama item/servis ganjaran
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS reward_item_name TEXT;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS reward_item_id UUID;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS points_multiplier NUMERIC(5, 2) DEFAULT 1.0;

-- 3. Pastikan kebenaran PostgREST RLS sentiasa aktif
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

-- Makluman:
-- Sistem aplikasi Ngam Business telah dilengkapi mekanisma sandaran automatik (embedded tags [Reward: xxx] dalam description)
-- jadi baucar ganjaran tetap berfungsi 100% walaupun sebelum skrip SQL ini dijalankan di Supabase.
-- <<< END: Ngam_Business/update_vouchers_support_rewards.sql >>>


-- >>> START: Ngam_Business/fix_vouchers_permissions.sql <<<
-- =========================================================================================
-- FIX PERMISSION DENIED (42501) FOR VOUCHERS TABLE
-- Sila 'Run' skrip ini dalam Supabase Dashboard -> SQL Editor
-- =========================================================================================

-- 1. Berikan kebenaran CRUD pada jadual vouchers & voucher_usages
GRANT SELECT, INSERT, UPDATE, DELETE ON public.vouchers TO authenticated;
GRANT SELECT ON public.vouchers TO anon;
GRANT ALL ON public.vouchers TO service_role;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.voucher_usages TO authenticated;
GRANT SELECT, INSERT ON public.voucher_usages TO anon;
GRANT ALL ON public.voucher_usages TO service_role;

-- 2. Pastikan subquery RLS untuk perniagaan & staf dapat dibaca
GRANT SELECT ON public.businesses TO anon, authenticated;
GRANT SELECT ON public.team_members TO authenticated;
GRANT SELECT ON public.user_roles TO authenticated;

-- 3. Kebenaran pelaksanaan fungsi RPC validate_voucher_discount
GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;
-- <<< END: Ngam_Business/fix_vouchers_permissions.sql >>>


-- >>> START: Ngam_Business/fix_orders_kds_status.sql <<<
-- =============================================================================
-- FIX: Kemas kini check constraint pada orders.status untuk menyokong KDS
-- Supabase Dashboard -> SQL Editor -> Run
-- =============================================================================

-- 1. Gugurkan kekangan semakan status lama jika ada
ALTER TABLE public.orders 
  DROP CONSTRAINT IF EXISTS orders_status_check;

-- 2. Tambah kekangan baharu yang merangkumi status KDS & Pesanan Lengkap
ALTER TABLE public.orders 
  ADD CONSTRAINT orders_status_check 
  CHECK (status IN ('pending', 'preparing', 'cooking', 'ready', 'completed', 'cancelled'));

-- 3. Cipta indeks carian laju untuk status pesanan
CREATE INDEX IF NOT EXISTS idx_orders_status ON public.orders(status);
CREATE INDEX IF NOT EXISTS idx_orders_business_status ON public.orders(business_id, status);
-- <<< END: Ngam_Business/fix_orders_kds_status.sql >>>


-- >>> START: Ngam/fix_rls_policies.sql <<<
-- =========================================================================================
-- FAIL INI TELAH DIKEMASKINI DENGAN TAHAP KESELAMATAN KUKUH (HARDENED RLS)
-- Sila rujuk skrip penuh sistem di: C:\Project\supabase_rls_hardening.sql
-- =========================================================================================

-- Buang polisi lama yang tidak selamat (WITH CHECK true / USING true)
DO $$ BEGIN
  DROP POLICY IF EXISTS "Business owners can insert their products" ON public.business_products;
  DROP POLICY IF EXISTS "Business owners can update their products" ON public.business_products;
  DROP POLICY IF EXISTS "Business owners can delete their products" ON public.business_products;
  DROP POLICY IF EXISTS "Public can view active products" ON public.business_products;
  DROP POLICY IF EXISTS "Owners manage products" ON public.business_products;
  DROP POLICY IF EXISTS "Products select policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products insert policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products update policy" ON public.business_products;
  DROP POLICY IF EXISTS "Products delete policy" ON public.business_products;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1. Pelanggan boleh lihat produk aktif; Pemilik/staf boleh lihat semua produk kedai mereka
DROP POLICY IF EXISTS "Products select policy" ON public.business_products;
CREATE POLICY "Products select policy"
  ON public.business_products FOR SELECT
  USING (
    is_active = true OR 
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 2. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh cipta produk
DROP POLICY IF EXISTS "Products insert policy" ON public.business_products;
CREATE POLICY "Products insert policy"
  ON public.business_products FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 3. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh kemaskini produk kedai mereka sendiri
DROP POLICY IF EXISTS "Products update policy" ON public.business_products;
CREATE POLICY "Products update policy"
  ON public.business_products FOR UPDATE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );

-- 4. HANYA Pemilik Kedai atau Pengurus/Super Admin boleh padam produk kedai mereka sendiri
DROP POLICY IF EXISTS "Products delete policy" ON public.business_products;
CREATE POLICY "Products delete policy"
  ON public.business_products FOR DELETE TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_products.shop_id AND b.owner_user_id = auth.uid()) OR
    EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = business_products.shop_id AND tm.user_id = auth.uid() AND tm.role IN ('tenant_admin', 'manager') AND tm.status = 'active') OR
    EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin')
  );
-- <<< END: Ngam/fix_rls_policies.sql >>>


-- >>> START: Ngam/supabase/migrations/20261030_customer_booking_hardening.sql <<<
-- =============================================================================
-- Ngam — Customer booking hardening (soft launch)           2026-10-30
-- Run in: Supabase Dashboard → SQL Editor.
--
-- ORDER OF OPERATIONS
--   STEP 1  (safe — run NOW, before/with the new app release)
--   STEP 2  (run AFTER the new customer app/PWA is live — it removes the public
--            read access to the bookings table, so old app versions would stop
--            seeing booked slots)
--   STEP 3  (optional — hard guarantee against double-booking at DB level)
-- =============================================================================


-- ───────────────────────── STEP 1 ─────────────────────────

-- 1a. A customer must be able to promote their own slot hold → 'pending'.
--     (The old WITH CHECK allowed ONLY status='cancelled', so confirming a
--      booking was silently rejected and rows stayed in 'holding'.)
DROP POLICY IF EXISTS "Users can update own booking" ON public.bookings;
CREATE POLICY "Users can update own booking"
  ON public.bookings FOR UPDATE TO authenticated
  USING (
    (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
    AND status IN ('holding', 'pending')
  )
  WITH CHECK (
    (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
    AND status IN ('holding', 'pending', 'cancelled')
  );

-- 1b. A customer may delete their own *unconfirmed hold* (releases the slot).
DROP POLICY IF EXISTS "Users can delete own holds" ON public.bookings;
CREATE POLICY "Users can delete own holds"
  ON public.bookings FOR DELETE TO authenticated
  USING (
    status = 'holding'
    AND (customer_id = auth.uid() OR (booking_metadata->>'customer_auth_id') = auth.uid()::text)
  );

-- 1c. Privacy-safe slot availability (NO names / phones / notes are exposed).
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name', b.booking_metadata->>'provider_name',
      'staff_id',      b.booking_metadata->>'staff_id'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- 1d. Housekeeping: abandoned holds older than 1 day (run occasionally / via cron).
-- DELETE FROM public.bookings WHERE status = 'holding' AND created_at < now() - interval '1 day';


-- ───────────────────────── STEP 2 ─────────────────────────
-- Run only after the new customer app is deployed.
-- Today ANY visitor (even logged-out) can read EVERY booking incl. customer
-- names + phone numbers (booking_metadata). This closes that PDPA exposure.
--
-- (Merchant app is unaffected: it uses the "Business manage bookings" policy.)
-- If you have a separate admin app that reads bookings with a normal login
-- (not service-role), add a super-admin SELECT policy for it before running.

-- DROP POLICY IF EXISTS "Public can view bookings for slot check" ON public.bookings;
-- DROP POLICY IF EXISTS "Customers read own bookings" ON public.bookings;
-- CREATE POLICY "Customers read own bookings"
--   ON public.bookings FOR SELECT TO authenticated
--   USING (
--     customer_id = auth.uid()
--     OR (booking_metadata->>'customer_auth_id') = auth.uid()::text
--   );


-- ───────────────────────── STEP 3 (optional) ─────────────────────────
-- Hard double-booking guard: one active booking per business + date + time +
-- staff (NULL staff = "any staff"). First check for existing duplicates:
--
--   SELECT business_id, booking_date, booking_time, staff_id, count(*)
--   FROM public.bookings
--   WHERE status NOT IN ('cancelled','rejected','declined','no_show','completed')
--   GROUP BY 1,2,3,4 HAVING count(*) > 1;
--
-- If that returns no rows:
--
-- CREATE UNIQUE INDEX IF NOT EXISTS uq_bookings_active_slot
--   ON public.bookings (
--     business_id, booking_date, booking_time,
--     COALESCE(staff_id, '00000000-0000-0000-0000-000000000000'::uuid)
--   )
--   WHERE status IN ('holding', 'pending', 'confirmed', 'in_progress', 'preparing', 'ready');
--
-- NOTE: this also blocks a merchant from manually adding two walk-ins in the same
-- slot for the same staff. Skip this step if your businesses allow parallel
-- bookings (e.g. restaurants with many tables).
-- <<< END: Ngam/supabase/migrations/20261030_customer_booking_hardening.sql >>>


-- >>> START: Ngam/supabase/migrations/20261102_financial_security_and_payment_guard.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: FINANCIAL SECURITY, RLS HARDENING & ATOMIC VOUCHER/STOCK RPC (2026-11-02)
-- Run in: Supabase Dashboard -> SQL Editor
-- =========================================================================================

-- 1. Pastikan jadual orders mempunyai semua kolum kewangan & audit yang diperlukan
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_status TEXT DEFAULT 'unpaid',
  ADD COLUMN IF NOT EXISTS payment_method TEXT DEFAULT 'cash',
  ADD COLUMN IF NOT EXISTS payment_splits JSONB DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS payment_ref TEXT,
  ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ DEFAULT now();

-- 2. Pastikan jadual bookings mempunyai kolum total_price untuk kiraan hasil tepat
ALTER TABLE public.bookings
  ADD COLUMN IF NOT EXISTS total_price NUMERIC(12, 2) DEFAULT 0.00;

-- 3. Kekangan (Constraint) keselamatan nilai kewangan supaya tiada pesanan/baucar bernilai negatif
DO $$
BEGIN
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_total_non_negative;
  ALTER TABLE public.orders
    ADD CONSTRAINT orders_total_non_negative CHECK (total >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

DO $$
BEGIN
  ALTER TABLE public.vouchers DROP CONSTRAINT IF EXISTS vouchers_discount_non_negative;
  ALTER TABLE public.vouchers
    ADD CONSTRAINT vouchers_discount_non_negative CHECK (discount_value >= 0 AND min_spend >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- =========================================================================================
-- 4. ATOMIC SERVER-SIDE VOUCHER VALIDATION RPC (validate_voucher_discount)
--    Menyemak kesahan baucar, tarikh mula/luput, belanja minimum, kuota keseluruhan,
--    dan had penebusan setiap pengguna secara atomik di peringkat pangkalan data.
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.validate_voucher_discount(
  p_business_id UUID,
  p_code TEXT,
  p_subtotal NUMERIC,
  p_user_id UUID DEFAULT NULL,
  p_customer_phone TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_row RECORD;
  v_user_uses INT := 0;
  v_discount NUMERIC := 0;
  v_final NUMERIC := 0;
BEGIN
  IF p_subtotal IS NULL OR p_subtotal <= 0 THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Jumlah pesanan tidak sah.');
  END IF;

  SELECT *
  INTO v_row
  FROM public.vouchers
  WHERE UPPER(TRIM(code)) = UPPER(TRIM(p_code))
    AND (business_id = p_business_id OR business_id IS NULL)
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Kod baucar tidak wujud atau tidak sah untuk kedai ini.');
  END IF;

  IF v_row.is_active IS DISTINCT FROM true THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Baucar ini telah dinyahaktifkan.');
  END IF;

  IF v_row.start_date IS NOT NULL AND v_row.start_date > now() THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Tempoh promosi baucar ini belum bermula.');
  END IF;

  IF v_row.end_date IS NOT NULL AND v_row.end_date < now() THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Baucar ini telah tamat tempoh.');
  END IF;

  IF v_row.total_usage_limit IS NOT NULL AND v_row.total_usage_limit > 0
     AND COALESCE(v_row.times_used, 0) >= v_row.total_usage_limit THEN
    RETURN jsonb_build_object('valid', false, 'message', 'Kuota penebusan baucar ini telah habis.');
  END IF;

  IF p_subtotal < COALESCE(v_row.min_spend, 0) THEN
    RETURN jsonb_build_object(
      'valid', false,
      'message', 'Belanja minimum RM ' || TO_CHAR(v_row.min_spend, 'FM999990.00') || ' diperlukan.'
    );
  END IF;

  -- Semak had penebusan per pelanggan (berdasarkan user_id atau customer_phone)
  IF COALESCE(v_row.usage_limit_per_user, 0) > 0 AND (p_user_id IS NOT NULL OR (p_customer_phone IS NOT NULL AND LENGTH(TRIM(p_customer_phone)) > 0)) THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = v_row.id
      AND (
        (p_user_id IS NOT NULL AND vu.user_id = p_user_id)
        OR (p_customer_phone IS NOT NULL AND LENGTH(TRIM(p_customer_phone)) > 0 AND vu.customer_phone = TRIM(p_customer_phone))
      );

    IF v_user_uses >= v_row.usage_limit_per_user THEN
      RETURN jsonb_build_object('valid', false, 'message', 'Anda telah mencapai had penebusan untuk baucar ini.');
    END IF;
  END IF;

  -- Kira nilai diskaun
  IF LOWER(COALESCE(v_row.discount_type, 'fixed')) = 'percentage' THEN
    v_discount := ROUND((p_subtotal * COALESCE(v_row.discount_value, 0) / 100.0)::numeric, 2);
    IF v_row.max_discount_amount IS NOT NULL AND v_row.max_discount_amount > 0 AND v_discount > v_row.max_discount_amount THEN
      v_discount := v_row.max_discount_amount;
    END IF;
  ELSIF LOWER(COALESCE(v_row.discount_type, '')) = 'free_item' THEN
    v_discount := 0;
  ELSE
    v_discount := COALESCE(v_row.discount_value, 0);
  END IF;

  IF v_discount > p_subtotal THEN
    v_discount := p_subtotal;
  END IF;

  v_final := GREATEST(0, p_subtotal - v_discount);

  RETURN jsonb_build_object(
    'valid', true,
    'voucher_id', v_row.id,
    'code', v_row.code,
    'title', v_row.title,
    'discount_type', v_row.discount_type,
    'discount_amount', v_discount,
    'final_total', v_final,
    'is_free_item', LOWER(COALESCE(v_row.discount_type, '')) = 'free_item',
    'message', 'Baucar ' || v_row.code || ' sah digunakan!'
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.validate_voucher_discount(UUID, TEXT, NUMERIC, UUID, TEXT) TO anon, authenticated;

-- =========================================================================================
-- 5. TRIGGER PERLINDUNGAN INTEGRITI KEWANGAN ORDERS (prevent_illegal_order_mutation)
--    Menghalang pelanggan biasa (bukan pemilik perniagaan & bukan service_role) daripada:
--      a) Mengubah jumlah `total` atau `business_id` selepas pesanan dibuat
--      b) Membatalkan pesanan yang sudah berstatus 'preparing', 'ready', atau 'completed'
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.guard_order_financial_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := false;
BEGIN
  -- Benarkan service_role (Edge Functions / Webhook Bank) melakukan sebarang kemas kini sah
  IF current_setting('request.jwt.claim.role', true) = 'service_role' THEN
    RETURN NEW;
  END IF;

  -- Semak sama ada pengguna semasa ialah pemilik perniagaan bagi pesanan ini
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = OLD.business_id
      AND (b.owner_id = auth.uid() OR b.id = auth.uid())
  ) INTO v_is_merchant;

  -- Jika BUKAN peniaga (iaitu pelanggan biasa):
  IF NOT v_is_merchant THEN
    -- 1. Pelanggan tidak boleh mengubah nilai total atau business_id pesanan
    IF NEW.total IS DISTINCT FROM OLD.total OR NEW.business_id IS DISTINCT FROM OLD.business_id THEN
      RAISE EXCEPTION 'Tidak dibenarkan mengubah jumlah harga pesanan selepas dihantar.';
    END IF;

    -- 2. Pelanggan hanya boleh membatalkan pesanan ketika status masih 'pending'
    IF NEW.status = 'cancelled' AND OLD.status NOT IN ('pending', 'holding') THEN
      RAISE EXCEPTION 'Pesanan sedang disediakan oleh kedai dan tidak boleh dibatalkan sendiri.';
    END IF;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_order_financial_integrity ON public.orders;
CREATE TRIGGER trg_guard_order_financial_integrity
  BEFORE UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_order_financial_integrity();

-- =========================================================================================
-- 6. SECURE WALLET TOP-UP & WITHDRAWAL HARDENING
--    Menghalang pengguna daripada memanggil top_up_wallet atau withdraw_wallet untuk
--    user_id orang lain atau memasukkan nilai negatif.
-- =========================================================================================
CREATE OR REPLACE FUNCTION public.top_up_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  new_balance DECIMAL;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amaun tambah nilai mestilah lebih besar daripada RM 0.00';
  END IF;

  IF current_setting('request.jwt.claim.role', true) <> 'service_role' AND auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Akses ditolak: Tidak dibenarkan mengubah dompet pengguna lain.';
  END IF;

  UPDATE public.users
  SET user_balance = COALESCE(user_balance, 0) + p_amount
  WHERE id = p_user_id
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.transactions (user_id, type, amount)
  VALUES (p_user_id, 'topup', p_amount);

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

CREATE OR REPLACE FUNCTION public.withdraw_wallet(
  p_user_id UUID,
  p_amount DECIMAL
) RETURNS json AS $$
DECLARE
  current_balance DECIMAL;
  new_balance DECIMAL;
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 THEN
    RAISE EXCEPTION 'Amaun pengeluaran mestilah lebih besar daripada RM 0.00';
  END IF;

  IF current_setting('request.jwt.claim.role', true) <> 'service_role' AND auth.uid() IS DISTINCT FROM p_user_id THEN
    RAISE EXCEPTION 'Akses ditolak: Tidak dibenarkan mengeluarkan dana daripada dompet pengguna lain.';
  END IF;

  SELECT COALESCE(user_balance, 0) INTO current_balance FROM public.users WHERE id = p_user_id FOR UPDATE;

  IF current_balance < p_amount THEN
    RAISE EXCEPTION 'Baki tidak mencukupi. Baki semasa: RM%, diperlukan: RM%.', current_balance, p_amount;
  END IF;

  UPDATE public.users
  SET user_balance = current_balance - p_amount
  WHERE id = p_user_id
  RETURNING user_balance INTO new_balance;

  INSERT INTO public.transactions (user_id, type, amount)
  VALUES (p_user_id, 'withdrawal', -p_amount);

  RETURN json_build_object('success', true, 'new_balance', new_balance);
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261102_financial_security_and_payment_guard.sql >>>


-- >>> START: Ngam/supabase/migrations/20261105_fintech_security_audit_and_chip_hardening.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: FINTECH & SECURITY ARCHITECTURE HARDENING MIGRATION (2026-11-05)
-- Kategori: SECURITY PATCH / FINANCIAL INTEGRITY / RLS HARDENING / CHIP WEBHOOK GUARD
-- Sistem Terlibat: Ngam (Pelanggan) | Ngam Business (Peniaga) | Ngam Admin | Ngam Teams
-- Deskripsi:
--   1. Zero Auto-Withdrawal (Manual Payout Gate via `payout_requests`)
--   2. Integer Cents & NUMERIC(12,2) Financial Integrity + Non-Negative Constraints
--   3. Auto-Initialization of `merchant_balances` on Business Creation + Backfill
--   4. Strict RLS Lockdown & Column-Level Financial Mutation Guards (Orders, Users, Businesses)
--   5. Server-Side Order/Booking, Voucher, Commission & Gateway Fee Calculation RPC
--   6. Webhook Idempotency Ledger & Atomic Merchant Settlement Credit RPC
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
-- =========================================================================================
-- 1. FINANCIAL INTEGRITY: STANDARDIZE NUMERIC(12,2), CENTS COLUMNS & CHECK (>= 0) CONSTRAINTS
-- =========================================================================================

-- 1.1 Ensure `users.user_balance` is NUMERIC(12,2) and strictly non-negative
ALTER TABLE public.users
  ALTER COLUMN user_balance TYPE NUMERIC(12, 2) USING ROUND(COALESCE(user_balance, 0)::numeric, 2),
  ALTER COLUMN user_balance SET DEFAULT 0.00,
  ALTER COLUMN user_balance SET NOT NULL;

DO $$ BEGIN
  ALTER TABLE public.users DROP CONSTRAINT IF EXISTS users_balance_non_negative;
  ALTER TABLE public.users ADD CONSTRAINT users_balance_non_negative CHECK (user_balance >= 0.00);
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1.2 Ensure `orders` financial columns have exact precision and integer cents representation
ALTER TABLE public.orders
  ALTER COLUMN total TYPE NUMERIC(12, 2) USING ROUND(COALESCE(total, 0)::numeric, 2),
  ADD COLUMN IF NOT EXISTS subtotal_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS discount_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS gateway_fee_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS platform_commission_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS merchant_net_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS chip_purchase_id TEXT;

DO $$ BEGIN
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_financial_non_negative;
  ALTER TABLE public.orders ADD CONSTRAINT orders_financial_non_negative CHECK (
    total >= 0.00 AND
    subtotal_cents >= 0 AND
    discount_cents >= 0 AND
    gateway_fee_cents >= 0 AND
    platform_commission_cents >= 0 AND
    merchant_net_cents >= 0 AND
    total_cents >= 0
  );
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1.3 Merchant Wallets / Balances Ledger Table (Integer Cents + NUMERIC(12,2))
CREATE TABLE IF NOT EXISTS public.merchant_balances (
  business_id             UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE RESTRICT,
  available_balance_cents BIGINT NOT NULL DEFAULT 0 CHECK (available_balance_cents >= 0),
  pending_payout_cents    BIGINT NOT NULL DEFAULT 0 CHECK (pending_payout_cents >= 0),
  lifetime_gross_cents    BIGINT NOT NULL DEFAULT 0 CHECK (lifetime_gross_cents >= 0),
  lifetime_net_cents      BIGINT NOT NULL DEFAULT 0 CHECK (lifetime_net_cents >= 0),
  available_balance       NUMERIC(12, 2) GENERATED ALWAYS AS (ROUND((available_balance_cents / 100.0)::numeric, 2)) STORED,
  pending_payout_balance  NUMERIC(12, 2) GENERATED ALWAYS AS (ROUND((pending_payout_cents / 100.0)::numeric, 2)) STORED,
  currency                TEXT NOT NULL DEFAULT 'MYR',
  updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 1.3b Auto-initialize `merchant_balances` (0 balance) for all existing businesses
INSERT INTO public.merchant_balances (
  business_id,
  available_balance_cents,
  pending_payout_cents,
  lifetime_gross_cents,
  lifetime_net_cents
)
SELECT id, 0, 0, 0, 0
FROM public.businesses
ON CONFLICT (business_id) DO NOTHING;

-- 1.3c Trigger to auto-initialize `merchant_balances` (0 balance) whenever a new business is created
CREATE OR REPLACE FUNCTION public.init_merchant_balance_on_business_create()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.merchant_balances (
    business_id,
    available_balance_cents,
    pending_payout_cents,
    lifetime_gross_cents,
    lifetime_net_cents,
    updated_at
  ) VALUES (
    NEW.id,
    0,
    0,
    0,
    0,
    NOW()
  )
  ON CONFLICT (business_id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_init_merchant_balance ON public.businesses;
CREATE TRIGGER trg_auto_init_merchant_balance
  AFTER INSERT ON public.businesses
  FOR EACH ROW
  EXECUTE FUNCTION public.init_merchant_balance_on_business_create();

-- 1.4 Immutable Financial Ledger Entries Table (Double-Entry Audit Trail)
CREATE TABLE IF NOT EXISTS public.merchant_ledger_entries (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id         UUID NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  entry_type          TEXT NOT NULL CHECK (entry_type IN ('sale_credit', 'payout_hold', 'payout_completed', 'payout_rejected_refund', 'dispute_refund', 'adjustment')),
  amount_cents        BIGINT NOT NULL, -- positive for credit, negative for debit
  balance_after_cents BIGINT NOT NULL CHECK (balance_after_cents >= 0),
  reference_type      TEXT NOT NULL,   -- 'order', 'booking', 'payout_request'
  reference_id        TEXT NOT NULL,
  chip_purchase_id    TEXT,
  description         TEXT NOT NULL,
  metadata            JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_merchant_ledger_business_created
  ON public.merchant_ledger_entries(business_id, created_at DESC);

-- 1.5 Webhook Idempotency Table (Prevents Replay & Duplicate CHIP Callbacks)
CREATE TABLE IF NOT EXISTS public.processed_payment_webhooks (
  chip_purchase_id TEXT PRIMARY KEY,
  event_type       TEXT NOT NULL,
  target_type      TEXT NOT NULL, -- 'order' or 'booking'
  target_id        TEXT NOT NULL,
  paid_cents       BIGINT NOT NULL CHECK (paid_cents >= 0),
  raw_payload      JSONB NOT NULL,
  processed_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- =========================================================================================
-- 2. ZERO AUTO-WITHDRAWAL: MANUAL PAYOUT GATE (`payout_requests`)
-- =========================================================================================

CREATE TABLE IF NOT EXISTS public.payout_requests (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id          UUID NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  requested_by_user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  amount_cents         BIGINT NOT NULL CHECK (amount_cents >= 1000), -- Minimum RM 10.00 (1000 sen)
  amount               NUMERIC(12, 2) GENERATED ALWAYS AS (ROUND((amount_cents / 100.0)::numeric, 2)) STORED,
  bank_name            TEXT NOT NULL,
  bank_account_number  TEXT NOT NULL,
  bank_account_holder  TEXT NOT NULL,
  status               TEXT NOT NULL DEFAULT 'pending_approval'
                       CHECK (status IN ('pending_approval', 'approved_processing', 'completed', 'rejected')),
  admin_reviewer_id    UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  admin_reference_no   TEXT, -- Manual bank transfer / DuitNow receipt ref entered by Super Admin
  admin_notes          TEXT,
  reviewed_at          TIMESTAMPTZ,
  created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_payout_requests_business_status
  ON public.payout_requests(business_id, status, created_at DESC);

-- 2.1 Atomic RPC for Merchant Withdrawal Request (Manual Gate ONLY - Never calls Bank/CHIP API)
CREATE OR REPLACE FUNCTION public.request_merchant_payout(
  p_business_id UUID,
  p_amount_cents BIGINT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_owner_id UUID;
  v_avail_cents BIGINT;
  v_new_avail_cents BIGINT;
  v_bank_name TEXT;
  v_acc_no TEXT;
  v_acc_holder TEXT;
  v_payout_id UUID;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Pengesahan diperlukan (Unauthenticated).';
  END IF;

  IF p_amount_cents IS NULL OR p_amount_cents < 1000 THEN
    RAISE EXCEPTION 'Amaun pengeluaran minimum ialah RM 10.00 (1000 sen).';
  END IF;

  -- 1. Verify caller is the legitimate owner of this business
  SELECT owner_user_id INTO v_owner_id
  FROM public.businesses
  WHERE id = p_business_id AND status = 'active';

  IF v_owner_id IS NULL OR v_owner_id IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pemilik sah perniagaan boleh memohon pengeluaran dana.';
  END IF;

  -- 2. Fetch verified bank compliance details
  SELECT bank_name, account_number, account_holder
  INTO v_bank_name, v_acc_no, v_acc_holder
  FROM public.business_compliance
  WHERE business_id = p_business_id;

  IF v_bank_name IS NULL OR TRIM(v_bank_name) = '' OR v_acc_no IS NULL OR TRIM(v_acc_no) = '' THEN
    RAISE EXCEPTION 'Sila lengkapkan maklumat akaun bank perniagaan sebelum memohon pengeluaran.';
  END IF;

  -- 3. Ensure a row exists in `merchant_balances`, then lock it atomically (`FOR UPDATE`)
  INSERT INTO public.merchant_balances (business_id)
  VALUES (p_business_id)
  ON CONFLICT (business_id) DO NOTHING;

  SELECT available_balance_cents
  INTO v_avail_cents
  FROM public.merchant_balances
  WHERE business_id = p_business_id
  FOR UPDATE;

  IF NOT FOUND OR v_avail_cents < p_amount_cents THEN
    RAISE EXCEPTION 'Baki tidak mencukupi. Baki tersedia: RM %, diminta: RM %.',
      TO_CHAR(COALESCE(v_avail_cents, 0) / 100.0, 'FM999999990.00'),
      TO_CHAR(p_amount_cents / 100.0, 'FM999999990.00');
  END IF;

  v_new_avail_cents := v_avail_cents - p_amount_cents;

  -- 4. Move funds from `available_balance_cents` to `pending_payout_cents`
  UPDATE public.merchant_balances
  SET available_balance_cents = v_new_avail_cents,
      pending_payout_cents = pending_payout_cents + p_amount_cents,
      updated_at = NOW()
  WHERE business_id = p_business_id;

  -- 5. Insert payout request strictly with status 'pending_approval' (Zero Auto-Withdrawal)
  INSERT INTO public.payout_requests (
    business_id,
    requested_by_user_id,
    amount_cents,
    bank_name,
    bank_account_number,
    bank_account_holder,
    status
  ) VALUES (
    p_business_id,
    auth.uid(),
    p_amount_cents,
    v_bank_name,
    v_acc_no,
    COALESCE(v_acc_holder, ''),
    'pending_approval'
  ) RETURNING id INTO v_payout_id;

  -- 6. Record immutable ledger entry
  INSERT INTO public.merchant_ledger_entries (
    business_id,
    entry_type,
    amount_cents,
    balance_after_cents,
    reference_type,
    reference_id,
    description
  ) VALUES (
    p_business_id,
    'payout_hold',
    -p_amount_cents,
    v_new_avail_cents,
    'payout_request',
    v_payout_id::text,
    'Permohonan pengeluaran dana (Menunggu semakan & pindahan manual Super Admin)'
  );

  RETURN jsonb_build_object(
    'success', true,
    'payout_request_id', v_payout_id,
    'status', 'pending_approval',
    'amount_cents', p_amount_cents,
    'remaining_balance_cents', v_new_avail_cents
  );
END;
$$;

REVOKE ALL ON FUNCTION public.request_merchant_payout(UUID, BIGINT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.request_merchant_payout(UUID, BIGINT) TO authenticated;

-- 2.2 Disable direct client-side `top_up_wallet` and `withdraw_wallet` from `authenticated`
--     Top-ups must only be credited by the verified CHIP webhook (`service_role`),
--     and withdrawals must go through `request_merchant_payout`.
REVOKE EXECUTE ON FUNCTION public.top_up_wallet(UUID, DECIMAL) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.withdraw_wallet(UUID, DECIMAL) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.top_up_wallet(UUID, DECIMAL) TO service_role;
GRANT EXECUTE ON FUNCTION public.withdraw_wallet(UUID, DECIMAL) TO service_role;


-- =========================================================================================
-- 3. STRICT SUPABASE ROW LEVEL SECURITY (RLS) & COLUMN-LEVEL PROTECTION TRIGGERS
-- =========================================================================================

ALTER TABLE public.merchant_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.merchant_ledger_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payout_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.processed_payment_webhooks ENABLE ROW LEVEL SECURITY;

-- 3.1 Revoke direct write privileges on financial ledger/balance tables from `anon` and `authenticated`
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.merchant_balances FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.merchant_ledger_entries FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.payout_requests FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.wallet_transactions FROM anon, authenticated;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.business_platform_transactions FROM anon, authenticated;
REVOKE ALL ON public.processed_payment_webhooks FROM anon, authenticated;

-- 3.2 Strict SELECT-only RLS policies for `merchant_balances`, `merchant_ledger_entries`, `payout_requests`
DROP POLICY IF EXISTS "Merchant read own balance" ON public.merchant_balances;
CREATE POLICY "Merchant read own balance"
  ON public.merchant_balances FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin());

DROP POLICY IF EXISTS "Merchant read own ledger" ON public.merchant_ledger_entries;
CREATE POLICY "Merchant read own ledger"
  ON public.merchant_ledger_entries FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin());

DROP POLICY IF EXISTS "Merchant read own payout requests" ON public.payout_requests;
CREATE POLICY "Merchant read own payout requests"
  ON public.payout_requests FOR SELECT TO authenticated
  USING (public.is_business_owner(business_id) OR public.is_super_admin());

-- 3.3 Guard `users.user_balance` & `users.role` against client-side UPDATE tampering
CREATE OR REPLACE FUNCTION public.guard_user_sensitive_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Only `service_role` or internal SECURITY DEFINER RPCs (where current_user is postgres/supabase_admin) may mutate balance or role
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND current_user NOT IN ('postgres', 'supabase_admin') THEN
    IF NEW.user_balance IS DISTINCT FROM OLD.user_balance THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Baki dompet tidak boleh diubah secara terus dari klien.';
    END IF;
    IF NEW.role IS DISTINCT FROM OLD.role THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Peranan pengguna tidak boleh diubah secara terus dari klien.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_user_sensitive_columns ON public.users;
CREATE TRIGGER trg_guard_user_sensitive_columns
  BEFORE UPDATE ON public.users
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_user_sensitive_columns();

-- 3.4 Guard `businesses.platform_fee_percent` & `business_subscription_tier` against merchant tampering
CREATE OR REPLACE FUNCTION public.guard_business_financial_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF current_setting('request.jwt.claim.role', true) IS DISTINCT FROM 'service_role'
     AND current_user NOT IN ('postgres', 'supabase_admin')
     AND NOT public.is_super_admin() THEN
    IF NEW.platform_fee_percent IS DISTINCT FROM OLD.platform_fee_percent
       OR NEW.business_subscription_tier IS DISTINCT FROM OLD.business_subscription_tier THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Kadar komisen platform dan pelan langganan hanya boleh diubah oleh Super Admin.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_business_financial_columns ON public.businesses;
CREATE TRIGGER trg_guard_business_financial_columns
  BEFORE UPDATE ON public.businesses
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_business_financial_columns();

-- 3.5 Harden `guard_order_financial_integrity` on `public.orders`
--     Even when `v_is_merchant = true`, merchants/staff CANNOT manually set `payment_status = 'paid'`
--     on online/CHIP orders or alter calculated order financial columns.
CREATE OR REPLACE FUNCTION public.guard_order_financial_integrity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_is_merchant BOOLEAN := false;
BEGIN
  -- 1. Allow `service_role` (Verified CHIP Webhook Edge Function) or internal SECURITY DEFINER RPCs
  IF current_setting('request.jwt.claim.role', true) = 'service_role'
     OR current_user IN ('postgres', 'supabase_admin') THEN
    NEW.updated_at := now();
    RETURN NEW;
  END IF;

  -- 2. Block ALL clients (both customers AND merchants/staff) from mutating financial columns after creation
  IF NEW.total IS DISTINCT FROM OLD.total
     OR NEW.total_cents IS DISTINCT FROM OLD.total_cents
     OR NEW.subtotal_cents IS DISTINCT FROM OLD.subtotal_cents
     OR NEW.discount_cents IS DISTINCT FROM OLD.discount_cents
     OR NEW.gateway_fee_cents IS DISTINCT FROM OLD.gateway_fee_cents
     OR NEW.platform_commission_cents IS DISTINCT FROM OLD.platform_commission_cents
     OR NEW.merchant_net_cents IS DISTINCT FROM OLD.merchant_net_cents
     OR NEW.business_id IS DISTINCT FROM OLD.business_id
     OR NEW.chip_purchase_id IS DISTINCT FROM OLD.chip_purchase_id THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah pesanan, komisen, dan ID transaksi tidak boleh diubah dari klien.';
  END IF;

  -- 3. Block ALL clients (including merchants & staff, even when v_is_merchant = true)
  --    from manually setting `payment_status = 'paid'` on online/CHIP orders!
  IF NEW.payment_status = 'paid' AND OLD.payment_status IS DISTINCT FROM 'paid' THEN
    IF OLD.chip_purchase_id IS NOT NULL
       OR COALESCE(OLD.source, '') <> 'pos'
       OR COALESCE(NEW.payment_method, '') NOT IN ('cash', 'split') THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Status bayaran dalam talian (CHIP) hanya boleh disahkan oleh Webhook CHIP rasmi (service_role).';
    END IF;
  END IF;

  -- 4. Prevent reverting an already 'paid' order's payment_status from the client
  IF OLD.payment_status = 'paid' AND NEW.payment_status IS DISTINCT FROM 'paid' THEN
    RAISE EXCEPTION 'Pelanggaran Keselamatan: Status pesanan yang telah dibayar tidak boleh diubah secara manual dari klien.';
  END IF;

  -- 5. Check if current user is the merchant/staff for operational status updates (e.g., preparing -> ready -> completed)
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = OLD.business_id
      AND (b.owner_user_id = auth.uid() OR public.is_business_owner_or_staff(OLD.business_id))
  ) INTO v_is_merchant;

  IF NOT v_is_merchant THEN
    -- Customers cannot change payment_status at all
    IF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
      RAISE EXCEPTION 'Pelanggaran Keselamatan: Pelanggan tidak dibenarkan mengubah status pembayaran.';
    END IF;

    -- Customers can only cancel an order while it is still 'pending' or 'holding'
    IF NEW.status = 'cancelled' AND OLD.status NOT IN ('pending', 'holding') THEN
      RAISE EXCEPTION 'Pesanan sedang disediakan oleh kedai dan tidak boleh dibatalkan sendiri.';
    END IF;
  END IF;

  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_guard_order_financial_integrity ON public.orders;
CREATE TRIGGER trg_guard_order_financial_integrity
  BEFORE UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_order_financial_integrity();


-- =========================================================================================
-- 4. SERVER-SIDE ORDER & FEE CALCULATION RPC (`calculate_and_lock_order_for_chip`)
--    Calculates item prices from DB, validates vouchers, computes platform commission &
--    gateway fees strictly on the backend before CHIP checkout creation.
--    Supports both `orders` (UUID) and `bookings` (UUID or `RZRV-...` reference).
-- =========================================================================================

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(UUID, TEXT);

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT DEFAULT 'fpx' -- 'fpx', 'duitnow_qr', 'card'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_business RECORD;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_order_uuid UUID;
  v_calc_subtotal_cents BIGINT := 0;
  v_discount_cents BIGINT := 0;
  v_discounted_subtotal_cents BIGINT := 0;
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5, 2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;
BEGIN
  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'Order/Booking reference is required.';
  END IF;

  -- Check if p_order_id is a valid UUID
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- CASE A: Booking reference starting with 'RZRV-' or matching `bookings` table
  IF p_order_id LIKE 'RZRV-%' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_order_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    -- Try locking in `orders` first
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      -- If not found in `orders`, check `bookings` by UUID
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- Handle Booking calculation if target is a booking
  IF v_is_booking THEN
    IF COALESCE(v_booking.booking_metadata->>'payment_status', '') = 'paid' THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSIF v_is_order THEN
    -- CASE B: Standard Order in `public.orders`
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

  -- Fetch merchant commission configuration from `businesses`
  SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
  INTO v_business
  FROM public.businesses
  WHERE id = v_order.business_id;

  -- Recompute subtotal strictly from `order_items` joined with authoritative `business_products` prices
  SELECT COALESCE(SUM(
    ROUND(COALESCE(bp.price, oi.unit_price, 0) * 100)::bigint * GREATEST(oi.quantity, 1)
  ), 0)
  INTO v_calc_subtotal_cents
  FROM public.order_items oi
  LEFT JOIN public.business_products bp ON bp.id = oi.product_id
  WHERE oi.order_id = v_order.id;

  -- Fallback if order has no separate `order_items` rows
  IF v_calc_subtotal_cents <= 0 THEN
    v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
  END IF;

  v_discount_cents := LEAST(COALESCE(v_order.discount_cents, 0), v_calc_subtotal_cents);
  v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);

  -- Calculate Gateway Fee & Platform Commission (Under RM 10.00 = 0% platform commission)
  IF v_discounted_subtotal_cents < 1000 THEN
    v_commission_cents := 0;
  ELSE
    v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
    v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
  END IF;

  -- Gateway processing fee calculation:
  -- FPX: RM 1.00 (100 sen) minimum or 1.5%, whichever is higher
  -- Card: 2.4%
  -- DuitNow QR: 1.0% (minimum RM 0.20 / 20 sen)
  IF LOWER(p_payment_channel) = 'fpx' THEN
    v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
  ELSIF LOWER(p_payment_channel) = 'card' THEN
    v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
  ELSE
    v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
  END IF;

  v_customer_total_cents := v_discounted_subtotal_cents;
  v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

  -- Persist authoritative server-calculated cents onto `orders`
  UPDATE public.orders
  SET subtotal_cents = v_calc_subtotal_cents,
      discount_cents = v_discount_cents,
      gateway_fee_cents = v_gateway_fee_cents,
      platform_commission_cents = v_commission_cents,
      merchant_net_cents = v_merchant_net_cents,
      total_cents = v_customer_total_cents,
      total = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
      updated_at = NOW()
  WHERE id = v_order.id;

  RETURN jsonb_build_object(
    'target_type', 'order',
    'order_id', v_order.id,
    'business_id', v_order.business_id,
    'business_name', v_business.business_name,
    'subtotal_cents', v_calc_subtotal_cents,
    'discount_cents', v_discount_cents,
    'gateway_fee_cents', v_gateway_fee_cents,
    'platform_commission_cents', v_commission_cents,
    'merchant_net_cents', v_merchant_net_cents,
    'total_cents', v_customer_total_cents,
    'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
  );
  ELSE
    RAISE EXCEPTION 'Pesanan atau tempahan tidak ditemui untuk rujukan: %', p_order_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) TO service_role;


-- =========================================================================================
-- 5. ATOMIC IDEMPOTENT WEBHOOK SETTLEMENT RPC (`process_verified_chip_webhook`)
--    Executes inside a single locked PostgreSQL transaction:
--      a) Verifies idempotency (`processed_payment_webhooks`)
--      b) Verifies exact integer cents (`p_paid_cents >= expected_cents`)
--      c) Marks order or booking as `'paid'`
--      d) Auto-initializes or updates `merchant_balances` (`INSERT ... ON CONFLICT DO UPDATE`)
--      e) Appends `merchant_ledger_entries` and `business_platform_transactions`
-- =========================================================================================

CREATE OR REPLACE FUNCTION public.process_verified_chip_webhook(
  p_chip_purchase_id TEXT,
  p_event_type TEXT,
  p_reference_id TEXT,
  p_paid_cents BIGINT,
  p_payment_method TEXT,
  p_raw_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_ref_uuid UUID;
  v_expected_cents BIGINT;
  v_net_cents BIGINT;
  v_comm_cents BIGINT;
  v_gateway_cents BIGINT;
  v_new_balance_cents BIGINT;
  v_existing_meta JSONB;
  v_updated_meta JSONB;
BEGIN
  IF p_chip_purchase_id IS NULL OR TRIM(p_chip_purchase_id) = '' THEN
    RAISE EXCEPTION 'Missing chip_purchase_id';
  END IF;

  -- 1. IDEMPOTENCY CHECK: Has this `chip_purchase_id` already been processed?
  IF EXISTS (
    SELECT 1 FROM public.processed_payment_webhooks
    WHERE chip_purchase_id = p_chip_purchase_id
  ) THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', true,
      'message', 'Webhook already processed for purchase ' || p_chip_purchase_id
    );
  END IF;

  BEGIN
    v_ref_uuid := TRIM(p_reference_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- 2. Locate & lock target in `orders` or `bookings`
  IF p_reference_id LIKE 'RZRV-%' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_reference_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_ref_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_ref_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- =====================================================================================
  -- BRANCH A: BOOKING SETTLEMENT
  -- =====================================================================================
  IF v_is_booking THEN
    v_existing_meta := CASE
      WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
      THEN v_booking.booking_metadata
      ELSE '{}'::jsonb
    END;

    IF COALESCE(v_existing_meta->>'payment_status', '') = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', true,
        'type', 'booking',
        'id', v_booking.id,
        'message', 'Booking already marked as paid'
      );
    END IF;

    v_expected_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for booking %: expected % cents, received % cents',
        v_booking.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    v_comm_cents := CASE WHEN p_paid_cents < 1000 THEN 0 ELSE ROUND(p_paid_cents * 0.05)::bigint END;
    v_gateway_cents := GREATEST(20, ROUND(p_paid_cents * 0.015)::bigint);
    v_net_cents := GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents);

    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, COALESCE(p_event_type, 'purchase.paid'), 'booking',
      v_booking.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    v_updated_meta := v_existing_meta || jsonb_build_object(
      'payment_status', 'paid',
      'payment_method', COALESCE(p_payment_method, 'chip_online'),
      'transaction_ref', p_chip_purchase_id,
      'verified_by_webhook', true,
      'paid_cents', p_paid_cents,
      'paid_at', NOW()
    );

    UPDATE public.bookings
    SET booking_metadata = v_updated_meta
    WHERE id = v_booking.id;

    -- Auto-initialize or atomically credit `merchant_balances`
    INSERT INTO public.merchant_balances (
      business_id, available_balance_cents, lifetime_gross_cents, lifetime_net_cents, updated_at
    ) VALUES (
      v_booking.business_id, v_net_cents, p_paid_cents, v_net_cents, NOW()
    )
    ON CONFLICT (business_id) DO UPDATE
    SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
        lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
        lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
        updated_at              = NOW()
    RETURNING available_balance_cents INTO v_new_balance_cents;

    INSERT INTO public.merchant_ledger_entries (
      business_id, entry_type, amount_cents, balance_after_cents,
      reference_type, reference_id, chip_purchase_id, description, metadata
    ) VALUES (
      v_booking.business_id, 'sale_credit', v_net_cents, v_new_balance_cents,
      'booking', v_booking.id::text, p_chip_purchase_id,
      'Kredit tempahan servis bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'net_cents', v_net_cents
      )
    );

    INSERT INTO public.business_platform_transactions (
      business_id, customer_id, booking_id, amount, currency, platform_fee_amount, status
    ) VALUES (
      v_booking.business_id, v_booking.customer_id, v_booking.id,
      ROUND((p_paid_cents / 100.0)::numeric, 2), 'MYR',
      ROUND((v_comm_cents / 100.0)::numeric, 2), 'completed'
    );

    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', false,
      'type', 'booking',
      'id', v_booking.id,
      'payment_status', 'paid',
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );
  ELSIF v_is_order THEN
    -- =====================================================================================
    -- BRANCH B: ORDER SETTLEMENT
    -- =====================================================================================
    IF v_order.payment_status = 'paid' THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', true,
      'type', 'order',
      'id', v_order.id,
      'message', 'Order already marked as paid: ' || p_reference_id
    );
  END IF;

  -- 3. STRICT SERVER-SIDE INTEGER CENTS VALIDATION
  v_expected_cents := CASE
    WHEN COALESCE(v_order.total_cents, 0) > 0 THEN v_order.total_cents
    ELSE ROUND(COALESCE(v_order.total, 0) * 100)::bigint
  END;

  IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
    RAISE EXCEPTION 'Amount mismatch for order %: expected % cents, received % cents',
      v_order.id, v_expected_cents, COALESCE(p_paid_cents, 0);
  END IF;

  v_comm_cents := COALESCE(v_order.platform_commission_cents, 0);
  v_gateway_cents := COALESCE(v_order.gateway_fee_cents, 0);
  v_net_cents := CASE
    WHEN COALESCE(v_order.merchant_net_cents, 0) > 0 THEN v_order.merchant_net_cents
    ELSE GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents)
  END;

  -- 4. Record webhook in idempotency table FIRST (Unique PK guarantees single execution)
  INSERT INTO public.processed_payment_webhooks (
    chip_purchase_id,
    event_type,
    target_type,
    target_id,
    paid_cents,
    raw_payload
  ) VALUES (
    p_chip_purchase_id,
    COALESCE(p_event_type, 'purchase.paid'),
    'order',
    v_order.id::text,
    p_paid_cents,
    COALESCE(p_raw_payload, '{}'::jsonb)
  );

  -- 5. Update order status to 'paid'
  UPDATE public.orders
  SET payment_status = 'paid',
      payment_method = COALESCE(p_payment_method, 'chip_online'),
      payment_ref = p_chip_purchase_id,
      chip_purchase_id = p_chip_purchase_id,
      paid_at = NOW(),
      updated_at = NOW()
  WHERE id = v_order.id;

  -- 6. Auto-initialize or atomically credit `merchant_balances` (`INSERT ... ON CONFLICT DO UPDATE`)
  INSERT INTO public.merchant_balances (
    business_id,
    available_balance_cents,
    lifetime_gross_cents,
    lifetime_net_cents,
    updated_at
  ) VALUES (
    v_order.business_id,
    v_net_cents,
    p_paid_cents,
    v_net_cents,
    NOW()
  )
  ON CONFLICT (business_id) DO UPDATE
  SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
      lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
      lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
      updated_at              = NOW()
  RETURNING available_balance_cents INTO v_new_balance_cents;

  -- 7. Insert immutable ledger credit entry
  INSERT INTO public.merchant_ledger_entries (
    business_id,
    entry_type,
    amount_cents,
    balance_after_cents,
    reference_type,
    reference_id,
    chip_purchase_id,
    description,
    metadata
  ) VALUES (
    v_order.business_id,
    'sale_credit',
    v_net_cents,
    v_new_balance_cents,
    'order',
    v_order.id::text,
    p_chip_purchase_id,
    'Kredit jualan bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
    jsonb_build_object(
      'gross_cents', p_paid_cents,
      'platform_commission_cents', v_comm_cents,
      'gateway_fee_cents', v_gateway_cents,
      'net_cents', v_net_cents
    )
  );

  -- 8. Record platform fee in `business_platform_transactions`
  INSERT INTO public.business_platform_transactions (
    business_id,
    customer_id,
    order_id,
    amount,
    currency,
    platform_fee_amount,
    status
  ) VALUES (
    v_order.business_id,
    v_order.customer_id,
    v_order.id,
    ROUND((p_paid_cents / 100.0)::numeric, 2),
    'MYR',
    ROUND((v_comm_cents / 100.0)::numeric, 2),
    'completed'
  );

  RETURN jsonb_build_object(
    'success', true,
    'idempotent_skip', false,
    'type', 'order',
    'id', v_order.id,
    'payment_status', 'paid',
    'paid_cents', p_paid_cents,
    'merchant_net_cents', v_net_cents,
    'new_available_balance_cents', v_new_balance_cents
  );
  ELSE
    RAISE EXCEPTION 'Order or Booking not found for reference: %', p_reference_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) TO service_role;
-- [bootstrap] stripped top-level COMMIT;
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261105_fintech_security_audit_and_chip_hardening.sql >>>


-- >>> START: Ngam/supabase/migrations/20261109_fix_chip_record_unassigned_bug.sql <<<
-- =========================================================================================
-- MIGRATION: 20261109_fix_chip_record_unassigned_bug.sql
-- DESCRIPTION: Fixes runtime PostgreSQL error 'record "v_booking" is not assigned yet'
--              in `calculate_and_lock_order_for_chip` and `process_verified_chip_webhook`.
--              Declares explicit %ROWTYPE variables and boolean flags so unassigned records
--              are never accessed when an order UUID is processed.
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);
DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_business RECORD;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_order_uuid UUID;
  v_calc_subtotal_cents BIGINT := 0;
  v_discount_cents BIGINT := 0;
  v_discounted_subtotal_cents BIGINT := 0;
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5, 2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;
BEGIN
  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'Order/Booking reference is required.';
  END IF;

  -- Check if p_order_id is a valid UUID
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- CASE A: Booking reference starting with 'RZRV-' or matching `bookings` table
  IF p_order_id LIKE 'RZRV-%' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_order_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    -- Try locking in `orders` first
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      -- If not found in `orders`, check `bookings` by UUID
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- Handle Booking calculation if target is a booking
  IF v_is_booking THEN
    IF COALESCE(v_booking.booking_metadata->>'payment_status', '') = 'paid' THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSIF v_is_order THEN
    -- CASE B: Standard Order in `public.orders`
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

    -- Fetch merchant commission configuration from `businesses`
    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_order.business_id;

    -- Recompute subtotal strictly from `order_items` joined with authoritative `business_products` prices
    SELECT COALESCE(SUM(
      ROUND(COALESCE(bp.price, oi.unit_price, 0) * 100)::bigint * GREATEST(oi.quantity, 1)
    ), 0)
    INTO v_calc_subtotal_cents
    FROM public.order_items oi
    LEFT JOIN public.business_products bp ON bp.id = oi.product_id
    WHERE oi.order_id = v_order.id;

    -- Fallback if order has no separate `order_items` rows
    IF v_calc_subtotal_cents <= 0 THEN
      v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
    END IF;

    v_discount_cents := LEAST(COALESCE(v_order.discount_cents, 0), v_calc_subtotal_cents);
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);

    -- Calculate Gateway Fee & Platform Commission (Under RM 10.00 = 0% platform commission)
    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    -- Persist authoritative server-calculated cents onto `orders`
    UPDATE public.orders
    SET subtotal_cents = v_calc_subtotal_cents,
        discount_cents = v_discount_cents,
        gateway_fee_cents = v_gateway_fee_cents,
        platform_commission_cents = v_commission_cents,
        merchant_net_cents = v_merchant_net_cents,
        total_cents = v_customer_total_cents,
        total = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
        updated_at = NOW()
    WHERE id = v_order.id;

    RETURN jsonb_build_object(
      'target_type', 'order',
      'order_id', v_order.id,
      'business_id', v_order.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', v_discount_cents,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSE
    RAISE EXCEPTION 'Pesanan atau tempahan tidak ditemui untuk rujukan: %', p_order_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) TO service_role;


CREATE OR REPLACE FUNCTION public.process_verified_chip_webhook(
  p_chip_purchase_id TEXT,
  p_event_type TEXT,
  p_reference_id TEXT,
  p_paid_cents BIGINT,
  p_payment_method TEXT,
  p_raw_payload JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_ref_uuid UUID;
  v_expected_cents BIGINT;
  v_net_cents BIGINT;
  v_comm_cents BIGINT;
  v_gateway_cents BIGINT;
  v_new_balance_cents BIGINT;
  v_existing_meta JSONB;
  v_updated_meta JSONB;
BEGIN
  IF p_chip_purchase_id IS NULL OR TRIM(p_chip_purchase_id) = '' THEN
    RAISE EXCEPTION 'Missing chip_purchase_id';
  END IF;

  -- 1. IDEMPOTENCY CHECK: Has this `chip_purchase_id` already been processed?
  IF EXISTS (
    SELECT 1 FROM public.processed_payment_webhooks
    WHERE chip_purchase_id = p_chip_purchase_id
  ) THEN
    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', true,
      'message', 'Webhook already processed for purchase ' || p_chip_purchase_id
    );
  END IF;

  BEGIN
    v_ref_uuid := TRIM(p_reference_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- 2. Locate & lock target in `orders` or `bookings`
  IF p_reference_id LIKE 'RZRV-%' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_reference_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_ref_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_ref_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- =====================================================================================
  -- BRANCH A: BOOKING SETTLEMENT
  -- =====================================================================================
  IF v_is_booking THEN
    v_existing_meta := CASE
      WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
      THEN v_booking.booking_metadata
      ELSE '{}'::jsonb
    END;

    IF COALESCE(v_existing_meta->>'payment_status', '') = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', true,
        'type', 'booking',
        'id', v_booking.id,
        'message', 'Booking already marked as paid'
      );
    END IF;

    v_expected_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for booking %: expected % cents, received % cents',
        v_booking.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    v_comm_cents := 0;
    v_gateway_cents := 0;
    v_net_cents := p_paid_cents;

    -- 3. Record webhook in idempotency table
    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, p_event_type, 'booking',
      v_booking.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    v_updated_meta := jsonb_set(
      jsonb_set(
        jsonb_set(
          v_existing_meta,
          '{payment_status}', '"paid"'::jsonb, true
        ),
        '{chip_purchase_id}', to_jsonb(p_chip_purchase_id), true
      ),
      '{paid_at}', to_jsonb(NOW()::text), true
    );

    UPDATE public.bookings
    SET booking_metadata = v_updated_meta
    WHERE id = v_booking.id;

    -- Credit merchant balance
    INSERT INTO public.merchant_balances (
      business_id, available_balance_cents, lifetime_gross_cents, lifetime_net_cents, updated_at
    ) VALUES (
      v_booking.business_id, v_net_cents, p_paid_cents, v_net_cents, NOW()
    )
    ON CONFLICT (business_id) DO UPDATE
    SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
        lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
        lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
        updated_at              = NOW()
    RETURNING available_balance_cents INTO v_new_balance_cents;

    INSERT INTO public.merchant_ledger_entries (
      business_id, entry_type, amount_cents, balance_after_cents,
      reference_type, reference_id, chip_purchase_id, description, metadata
    ) VALUES (
      v_booking.business_id, 'sale_credit', v_net_cents, v_new_balance_cents,
      'booking', v_booking.id::text, p_chip_purchase_id,
      'Kredit tempahan daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', 0,
        'gateway_fee_cents', 0,
        'net_cents', v_net_cents
      )
    );

    INSERT INTO public.business_platform_transactions (
      business_id, customer_id, booking_id, amount, currency, platform_fee_amount, status
    ) VALUES (
      v_booking.business_id, v_booking.customer_id, v_booking.id,
      ROUND((p_paid_cents / 100.0)::numeric, 2), 'MYR',
      ROUND((v_comm_cents / 100.0)::numeric, 2), 'completed'
    );

    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', false,
      'type', 'booking',
      'id', v_booking.id,
      'payment_status', 'paid',
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );
  ELSIF v_is_order THEN
    -- =====================================================================================
    -- BRANCH B: ORDER SETTLEMENT
    -- =====================================================================================
    IF v_order.payment_status = 'paid' THEN
      RETURN jsonb_build_object(
        'success', true,
        'idempotent_skip', true,
        'type', 'order',
        'id', v_order.id,
        'message', 'Order already marked as paid: ' || p_reference_id
      );
    END IF;

    -- 3. STRICT SERVER-SIDE INTEGER CENTS VALIDATION
    v_expected_cents := CASE
      WHEN COALESCE(v_order.total_cents, 0) > 0 THEN v_order.total_cents
      ELSE ROUND(COALESCE(v_order.total, 0) * 100)::bigint
    END;

    IF p_paid_cents IS NULL OR p_paid_cents <= 0 OR p_paid_cents < v_expected_cents THEN
      RAISE EXCEPTION 'Amount mismatch for order %: expected % cents, received % cents',
        v_order.id, v_expected_cents, COALESCE(p_paid_cents, 0);
    END IF;

    v_comm_cents := COALESCE(v_order.platform_commission_cents, 0);
    v_gateway_cents := COALESCE(v_order.gateway_fee_cents, 0);
    v_net_cents := CASE
      WHEN COALESCE(v_order.merchant_net_cents, 0) > 0 THEN v_order.merchant_net_cents
      ELSE GREATEST(0, p_paid_cents - v_comm_cents - v_gateway_cents)
    END;

    -- 4. Record webhook in idempotency table FIRST
    INSERT INTO public.processed_payment_webhooks (
      chip_purchase_id, event_type, target_type, target_id, paid_cents, raw_payload
    ) VALUES (
      p_chip_purchase_id, p_event_type, 'order',
      v_order.id::text, p_paid_cents, COALESCE(p_raw_payload, '{}'::jsonb)
    );

    -- 5. Mark order paid
    UPDATE public.orders
    SET payment_status = 'paid',
        payment_method = COALESCE(p_payment_method, payment_method, 'chip_online'),
        chip_purchase_id = p_chip_purchase_id,
        updated_at = NOW()
    WHERE id = v_order.id;

    -- 6. Credit merchant balance
    INSERT INTO public.merchant_balances (
      business_id,
      available_balance_cents,
      lifetime_gross_cents,
      lifetime_net_cents,
      updated_at
    ) VALUES (
      v_order.business_id,
      v_net_cents,
      p_paid_cents,
      v_net_cents,
      NOW()
    )
    ON CONFLICT (business_id) DO UPDATE
    SET available_balance_cents = public.merchant_balances.available_balance_cents + EXCLUDED.available_balance_cents,
        lifetime_gross_cents    = public.merchant_balances.lifetime_gross_cents + EXCLUDED.lifetime_gross_cents,
        lifetime_net_cents      = public.merchant_balances.lifetime_net_cents + EXCLUDED.lifetime_net_cents,
        updated_at              = NOW()
    RETURNING available_balance_cents INTO v_new_balance_cents;

    -- 7. Insert immutable ledger credit entry
    INSERT INTO public.merchant_ledger_entries (
      business_id,
      entry_type,
      amount_cents,
      balance_after_cents,
      reference_type,
      reference_id,
      chip_purchase_id,
      description,
      metadata
    ) VALUES (
      v_order.business_id,
      'sale_credit',
      v_net_cents,
      v_new_balance_cents,
      'order',
      v_order.id::text,
      p_chip_purchase_id,
      'Kredit jualan bersih daripada CHIP (' || COALESCE(p_payment_method, 'online') || ')',
      jsonb_build_object(
        'gross_cents', p_paid_cents,
        'platform_commission_cents', v_comm_cents,
        'gateway_fee_cents', v_gateway_cents,
        'net_cents', v_net_cents
      )
    );

    -- 8. Record platform fee in `business_platform_transactions`
    INSERT INTO public.business_platform_transactions (
      business_id,
      customer_id,
      order_id,
      amount,
      currency,
      platform_fee_amount,
      status
    ) VALUES (
      v_order.business_id,
      v_order.customer_id,
      v_order.id,
      ROUND((p_paid_cents / 100.0)::numeric, 2),
      'MYR',
      ROUND((v_comm_cents / 100.0)::numeric, 2),
      'completed'
    );

    RETURN jsonb_build_object(
      'success', true,
      'idempotent_skip', false,
      'type', 'order',
      'id', v_order.id,
      'payment_status', 'paid',
      'paid_cents', p_paid_cents,
      'merchant_net_cents', v_net_cents,
      'new_available_balance_cents', v_new_balance_cents
    );
  ELSE
    RAISE EXCEPTION 'Order or Booking not found for reference: %', p_reference_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_verified_chip_webhook(TEXT, TEXT, TEXT, BIGINT, TEXT, JSONB) TO service_role;
-- [bootstrap] stripped top-level COMMIT;
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261109_fix_chip_record_unassigned_bug.sql >>>


-- >>> START: Ngam/supabase/migrations/20261109_relax_business_industry_check.sql <<<
-- ==============================================================================
-- Migration: 20261109_relax_business_industry_check.sql
-- Description: Updates the CHECK constraint on businesses.business_industry to allow
--              extended industry categories if granular codes are submitted directly,
--              while maintaining backwards compatibility with core categories
--              ('fnb', 'barber', 'retail', 'services').
-- ==============================================================================

DO $$
BEGIN
  -- Drop existing strict check constraint if present
  IF EXISTS (
    SELECT 1 FROM pg_constraint 
    WHERE conname = 'businesses_business_industry_check'
  ) THEN
    ALTER TABLE public.businesses DROP CONSTRAINT businesses_business_industry_check;
  END IF;

  -- Add relaxed check constraint allowing core 4 categories plus granular category group identifiers
  ALTER TABLE public.businesses
    ADD CONSTRAINT businesses_business_industry_check
    CHECK (
      business_industry IN (
        -- Core 4 pillars
        'fnb', 'barber', 'retail', 'services',
        -- Extended catalog categories
        'beauty', 'pets', 'automotive', 'home_services',
        'sports', 'health', 'education', 'professional',
        'restaurant', 'cafe', 'barbershop', 'salon', 'minimarket'
      )
    );
END $$;
-- <<< END: Ngam/supabase/migrations/20261109_relax_business_industry_check.sql >>>


-- >>> START: Ngam/supabase/migrations/20261116_business_chat_integration.sql <<<
-- =============================================================================
-- Business <-> Customer Two-Way Chat Integration (Ngam & Ngam Business)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =============================================================================

-- 1. Extend public.conversations with business chat columns
ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS business_id UUID NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  ADD COLUMN IF NOT EXISTS context_type TEXT NULL,
  ADD COLUMN IF NOT EXISTS context_id UUID NULL,
  ADD COLUMN IF NOT EXISTS customer_unread_count INT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS business_unread_count INT NOT NULL DEFAULT 0;

-- Partial unique index: one conversation thread per (customer, business)
CREATE UNIQUE INDEX IF NOT EXISTS idx_conversations_customer_business
  ON public.conversations (user1_id, business_id)
  WHERE business_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_conversations_business_id
  ON public.conversations (business_id, updated_at DESC)
  WHERE business_id IS NOT NULL;

-- 2. Ensure helper functions & auto-sync between auth.users / businesses and public.users
CREATE OR REPLACE FUNCTION public.is_active_staff_of(
  p_business_id UUID,
  p_roles TEXT[] DEFAULT NULL
)
RETURNS BOOLEAN AS $$
BEGIN
  IF p_business_id IS NULL THEN
    RETURN FALSE;
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  ) THEN
    RETURN TRUE;
  END IF;
  IF to_regclass('public.team_members') IS NULL THEN
    RETURN FALSE;
  END IF;
  RETURN EXISTS (
    SELECT 1
    FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status != 'inactive'
      AND (p_roles IS NULL OR tm.role = ANY(p_roles))
  );
END;
$$ LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public;

-- Ensure any auth.users / business owner UUID exists in public.users so FK constraints never fail
CREATE OR REPLACE FUNCTION public.ensure_user_in_public_users(p_user_id UUID)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_email TEXT;
  v_name TEXT;
  v_role TEXT := 'customer';
BEGIN
  IF p_user_id IS NULL THEN
    RETURN;
  END IF;

  IF EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id) THEN
    RETURN;
  END IF;

  SELECT
    au.email,
    COALESCE(
      (SELECT b.business_name FROM public.businesses b WHERE b.owner_user_id = au.id LIMIT 1),
      au.raw_user_meta_data->>'full_name',
      au.raw_user_meta_data->>'name',
      split_part(au.email, '@', 1),
      'Pengguna Ngam'
    ),
    CASE
      WHEN EXISTS (SELECT 1 FROM public.businesses b WHERE b.owner_user_id = au.id) THEN 'business'
      ELSE 'customer'
    END
  INTO v_email, v_name, v_role
  FROM auth.users au
  WHERE au.id = p_user_id;

  IF v_name IS NOT NULL OR v_email IS NOT NULL THEN
    INSERT INTO public.users (id, role, user_name, user_email, created_at, updated_at)
    VALUES (p_user_id, v_role, COALESCE(v_name, 'Pengguna Ngam'), v_email, now(), now())
    ON CONFLICT (id) DO NOTHING;
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END;
$$;

-- Backfill all existing auth.users (including Ngam Business merchants & staff) into public.users
DO $$
BEGIN
  INSERT INTO public.users (id, role, user_name, user_email, created_at, updated_at)
  SELECT
    au.id,
    CASE
      WHEN EXISTS (SELECT 1 FROM public.businesses b WHERE b.owner_user_id = au.id) THEN 'business'
      ELSE 'customer'
    END,
    COALESCE(
      (SELECT b.business_name FROM public.businesses b WHERE b.owner_user_id = au.id LIMIT 1),
      au.raw_user_meta_data->>'full_name',
      au.raw_user_meta_data->>'name',
      split_part(au.email, '@', 1),
      'Pengguna Ngam'
    ),
    au.email,
    COALESCE(au.created_at, now()),
    now()
  FROM auth.users au
  WHERE NOT EXISTS (SELECT 1 FROM public.users pu WHERE pu.id = au.id)
  ON CONFLICT (id) DO NOTHING;
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

-- Trigger on businesses: whenever a business is created/updated, ensure owner_user_id exists in public.users
CREATE OR REPLACE FUNCTION public.trg_fn_sync_business_owner_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.ensure_user_in_public_users(NEW.owner_user_id);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_business_owner_user ON public.businesses;
CREATE TRIGGER trg_sync_business_owner_user
  BEFORE INSERT OR UPDATE ON public.businesses
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_sync_business_owner_user();

-- Trigger on conversations: auto-ensure user1_id, user2_id, and last_message_sender_id exist in public.users
CREATE OR REPLACE FUNCTION public.trg_fn_ensure_conversation_users()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_owner_id UUID;
BEGIN
  IF NEW.business_id IS NOT NULL THEN
    SELECT owner_user_id INTO v_owner_id
    FROM public.businesses
    WHERE id = NEW.business_id;
    IF v_owner_id IS NOT NULL THEN
      NEW.user2_id := v_owner_id;
    END IF;
  END IF;

  PERFORM public.ensure_user_in_public_users(NEW.user1_id);
  PERFORM public.ensure_user_in_public_users(NEW.user2_id);
  IF NEW.last_message_sender_id IS NOT NULL THEN
    PERFORM public.ensure_user_in_public_users(NEW.last_message_sender_id);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ensure_conversation_users ON public.conversations;
CREATE TRIGGER trg_ensure_conversation_users
  BEFORE INSERT OR UPDATE ON public.conversations
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_ensure_conversation_users();

-- Trigger on messages: auto-ensure sender_id exists in public.users before FK check
CREATE OR REPLACE FUNCTION public.trg_fn_ensure_message_sender()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.ensure_user_in_public_users(NEW.sender_id);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_ensure_message_sender ON public.messages;
CREATE TRIGGER trg_ensure_message_sender
  BEFORE INSERT OR UPDATE ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_ensure_message_sender();

-- 3. Additional RLS Policies for Business Owners & Active Staff (Ngam Teams)
DO $$ BEGIN
  DROP POLICY IF EXISTS "Business staff can view business conversations" ON public.conversations;
  DROP POLICY IF EXISTS "Business staff can insert business conversations" ON public.conversations;
  DROP POLICY IF EXISTS "Business staff can update business conversations" ON public.conversations;
  DROP POLICY IF EXISTS "Business staff can view business messages" ON public.messages;
  DROP POLICY IF EXISTS "Business staff can insert business messages" ON public.messages;
  DROP POLICY IF EXISTS "Participants and business staff can update messages read state" ON public.messages;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Business staff can view business conversations" ON public.conversations;
CREATE POLICY "Business staff can view business conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (
    business_id IS NOT NULL
    AND public.is_active_staff_of(business_id)
  );

DROP POLICY IF EXISTS "Business staff can insert business conversations" ON public.conversations;
CREATE POLICY "Business staff can insert business conversations"
  ON public.conversations FOR INSERT TO authenticated
  WITH CHECK (
    business_id IS NOT NULL
    AND public.is_active_staff_of(business_id)
  );

DROP POLICY IF EXISTS "Business staff can update business conversations" ON public.conversations;
CREATE POLICY "Business staff can update business conversations"
  ON public.conversations FOR UPDATE TO authenticated
  USING (
    business_id IS NOT NULL
    AND public.is_active_staff_of(business_id)
  )
  WITH CHECK (
    business_id IS NOT NULL
    AND public.is_active_staff_of(business_id)
  );

DROP POLICY IF EXISTS "Business staff can view business messages" ON public.messages;
CREATE POLICY "Business staff can view business messages"
  ON public.messages FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND c.business_id IS NOT NULL
        AND public.is_active_staff_of(c.business_id)
    )
  );

DROP POLICY IF EXISTS "Business staff can insert business messages" ON public.messages;
CREATE POLICY "Business staff can insert business messages"
  ON public.messages FOR INSERT TO authenticated
  WITH CHECK (
    sender_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND c.business_id IS NOT NULL
        AND public.is_active_staff_of(c.business_id)
    )
  );

DROP POLICY IF EXISTS "Participants and business staff can update messages read state" ON public.messages;
CREATE POLICY "Participants and business staff can update messages read state"
  ON public.messages FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user1_id = auth.uid()
          OR c.user2_id = auth.uid()
          OR (c.business_id IS NOT NULL AND public.is_active_staff_of(c.business_id))
        )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE c.id = conversation_id
        AND (
          c.user1_id = auth.uid()
          OR c.user2_id = auth.uid()
          OR (c.business_id IS NOT NULL AND public.is_active_staff_of(c.business_id))
        )
    )
  );

-- 4. RPC: Customer opens or creates a chat with a business
CREATE OR REPLACE FUNCTION public.get_or_create_business_conversation(
  p_business_id UUID,
  p_context_type TEXT DEFAULT NULL,
  p_context_id UUID DEFAULT NULL
)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_customer_id UUID := auth.uid();
  v_owner_id UUID;
  v_conv public.conversations;
BEGIN
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT owner_user_id INTO v_owner_id
  FROM public.businesses
  WHERE id = p_business_id;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Business not found';
  END IF;

  PERFORM public.ensure_user_in_public_users(v_customer_id);
  PERFORM public.ensure_user_in_public_users(v_owner_id);

  SELECT * INTO v_conv
  FROM public.conversations
  WHERE user1_id = v_customer_id
    AND business_id = p_business_id
  LIMIT 1;

  IF v_conv.id IS NULL THEN
    INSERT INTO public.conversations (
      user1_id,
      user2_id,
      business_id,
      context_type,
      context_id,
      updated_at
    )
    VALUES (
      v_customer_id,
      v_owner_id,
      p_business_id,
      COALESCE(p_context_type, 'general'),
      p_context_id,
      now()
    )
    ON CONFLICT (user1_id, business_id) WHERE business_id IS NOT NULL
    DO UPDATE SET
      user2_id     = EXCLUDED.user2_id,
      context_type = COALESCE(EXCLUDED.context_type, public.conversations.context_type),
      context_id   = COALESCE(EXCLUDED.context_id, public.conversations.context_id)
    RETURNING * INTO v_conv;
  ELSE
    UPDATE public.conversations
    SET user2_id     = v_owner_id,
        context_type = COALESCE(p_context_type, context_type),
        context_id   = COALESCE(p_context_id, context_id)
    WHERE id = v_conv.id
    RETURNING * INTO v_conv;
  END IF;

  RETURN v_conv;
END;
$$;

-- 5. RPC: Merchant or active staff opens or creates a chat with a customer
CREATE OR REPLACE FUNCTION public.merchant_open_conversation(
  p_business_id UUID,
  p_customer_id UUID,
  p_context_type TEXT DEFAULT NULL,
  p_context_id UUID DEFAULT NULL
)
RETURNS public.conversations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_caller UUID := auth.uid();
  v_owner_id UUID;
  v_conv public.conversations;
BEGIN
  IF v_caller IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT owner_user_id INTO v_owner_id
  FROM public.businesses
  WHERE id = p_business_id;

  IF v_owner_id IS NULL THEN
    RAISE EXCEPTION 'Business not found';
  END IF;

  IF v_caller <> v_owner_id AND NOT public.is_active_staff_of(p_business_id) THEN
    RAISE EXCEPTION 'Not authorized for this business';
  END IF;

  PERFORM public.ensure_user_in_public_users(p_customer_id);
  PERFORM public.ensure_user_in_public_users(v_owner_id);
  PERFORM public.ensure_user_in_public_users(v_caller);

  SELECT * INTO v_conv
  FROM public.conversations
  WHERE user1_id = p_customer_id
    AND business_id = p_business_id
  LIMIT 1;

  IF v_conv.id IS NULL THEN
    INSERT INTO public.conversations (
      user1_id,
      user2_id,
      business_id,
      context_type,
      context_id,
      updated_at
    )
    VALUES (
      p_customer_id,
      v_owner_id,
      p_business_id,
      COALESCE(p_context_type, 'general'),
      p_context_id,
      now()
    )
    ON CONFLICT (user1_id, business_id) WHERE business_id IS NOT NULL
    DO UPDATE SET
      user2_id     = EXCLUDED.user2_id,
      context_type = COALESCE(EXCLUDED.context_type, public.conversations.context_type),
      context_id   = COALESCE(EXCLUDED.context_id, public.conversations.context_id)
    RETURNING * INTO v_conv;
  ELSE
    UPDATE public.conversations
    SET user2_id     = v_owner_id,
        context_type = COALESCE(p_context_type, context_type),
        context_id   = COALESCE(p_context_id, context_id)
    WHERE id = v_conv.id
    RETURNING * INTO v_conv;
  END IF;

  RETURN v_conv;
END;
$$;

-- 5. RPC: Mark a business conversation as read for either customer or business side
CREATE OR REPLACE FUNCTION public.mark_business_conversation_read(
  p_conversation_id UUID,
  p_viewer_role TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_conv public.conversations;
  v_is_business_viewer BOOLEAN := FALSE;
BEGIN
  IF v_uid IS NULL THEN
    RETURN;
  END IF;

  SELECT * INTO v_conv
  FROM public.conversations
  WHERE id = p_conversation_id;

  IF v_conv.id IS NULL OR v_conv.business_id IS NULL THEN
    RETURN;
  END IF;

  IF p_viewer_role = 'business' THEN
    IF v_uid = v_conv.user2_id OR public.is_active_staff_of(v_conv.business_id) THEN
      v_is_business_viewer := TRUE;
    END IF;
  ELSIF p_viewer_role = 'customer' THEN
    v_is_business_viewer := FALSE;
  ELSE
    IF v_uid <> v_conv.user1_id AND (v_uid = v_conv.user2_id OR public.is_active_staff_of(v_conv.business_id)) THEN
      v_is_business_viewer := TRUE;
    END IF;
  END IF;

  IF v_is_business_viewer THEN
    UPDATE public.messages
    SET is_read = true
    WHERE conversation_id = p_conversation_id
      AND sender_id = v_conv.user1_id
      AND is_read = false;

    UPDATE public.conversations
    SET business_unread_count = 0,
        last_message_is_read = CASE
          WHEN last_message_sender_id = v_conv.user1_id THEN true
          ELSE last_message_is_read
        END
    WHERE id = p_conversation_id;
  ELSE
    IF v_uid = v_conv.user1_id THEN
      UPDATE public.messages
      SET is_read = true
      WHERE conversation_id = p_conversation_id
        AND sender_id <> v_conv.user1_id
        AND is_read = false;

      UPDATE public.conversations
      SET customer_unread_count = 0,
          last_message_is_read = CASE
            WHEN last_message_sender_id <> v_conv.user1_id THEN true
            ELSE last_message_is_read
          END
      WHERE id = p_conversation_id;
    END IF;
  END IF;
END;
$$;

-- 6. Trigger: Auto-update business conversation metadata, unread counters & customer notifications on new message
CREATE OR REPLACE FUNCTION public.handle_business_chat_message_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_conv public.conversations;
  v_biz_name TEXT;
  v_preview TEXT;
  v_is_customer_sender BOOLEAN;
BEGIN
  IF NEW.content LIKE '__SYSTEM__%' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_conv
  FROM public.conversations
  WHERE id = NEW.conversation_id;

  IF v_conv.id IS NULL OR v_conv.business_id IS NULL THEN
    RETURN NEW;
  END IF;

  v_is_customer_sender := (NEW.sender_id = v_conv.user1_id);
  v_preview := CASE
    WHEN NEW.image_url IS NOT NULL AND (NEW.content = 'Photo' OR NEW.content = 'Image' OR NEW.content = '') THEN '📷 Photo'
    ELSE left(NEW.content, 200)
  END;

  UPDATE public.conversations
  SET last_message = v_preview,
      last_message_sender_id = NEW.sender_id,
      last_message_is_read = false,
      updated_at = COALESCE(NEW.created_at, now()),
      business_unread_count = CASE
        WHEN v_is_customer_sender THEN COALESCE(business_unread_count, 0) + 1
        ELSE business_unread_count
      END,
      customer_unread_count = CASE
        WHEN NOT v_is_customer_sender THEN COALESCE(customer_unread_count, 0) + 1
        ELSE customer_unread_count
      END
  WHERE id = v_conv.id;

  -- Notify customer when business replies
  IF NOT v_is_customer_sender THEN
    BEGIN
      SELECT business_name INTO v_biz_name
      FROM public.businesses
      WHERE id = v_conv.business_id;

      INSERT INTO public.notifications (
        user_id,
        business_id,
        title,
        message,
        type,
        reference_id,
        is_read
      ) VALUES (
        v_conv.user1_id,
        v_conv.business_id,
        COALESCE(v_biz_name, 'Ngam Business'),
        left(v_preview, 160),
        CASE
          WHEN v_conv.context_type = 'order' THEN 'pesanan'
          WHEN v_conv.context_type = 'booking' THEN 'tempahan'
          ELSE 'sistem'
        END,
        v_conv.id::text,
        false
      );
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_on_business_chat_message_insert ON public.messages;
CREATE TRIGGER trg_on_business_chat_message_insert
  AFTER INSERT ON public.messages
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_business_chat_message_insert();

GRANT EXECUTE ON FUNCTION public.get_or_create_business_conversation(UUID, TEXT, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.merchant_open_conversation(UUID, UUID, TEXT, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_business_conversation_read(UUID, TEXT) TO authenticated;
-- <<< END: Ngam/supabase/migrations/20261116_business_chat_integration.sql >>>


-- >>> START: Ngam/supabase/migrations/20261118_dispute_mediation_system.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: SHOPEE-STYLE DISPUTE RESOLUTION & 3-WAY MEDIATION SYSTEM ("PEMERHATI & PENENTU")
-- Date: 2026-11-18
-- Systems: Ngam (Customer) | Ngam Business (Merchant) | Ngam Admin (Observer & Adjudicator)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
-- 1. Ensure `orders.status` allows 'preparing', 'in_progress', 'ready', 'disputed', 'refunded'
DO $$
DECLARE
  v_con RECORD;
BEGIN
  FOR v_con IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'public.orders'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) ILIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS %I', v_con.conname);
  END LOOP;

  ALTER TABLE public.orders
    ADD CONSTRAINT orders_status_check
    CHECK (status IN ('pending', 'preparing', 'in_progress', 'ready', 'completed', 'cancelled', 'disputed', 'refunded'));
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

-- 2. Main `public.disputes` Table (Supports both Product Orders & Service Bookings)
CREATE TABLE IF NOT EXISTS public.disputes (
  id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  case_number              TEXT NOT NULL UNIQUE,
  target_type              TEXT NOT NULL CHECK (target_type IN ('order', 'booking')),
  order_id                 UUID NULL REFERENCES public.orders(id) ON DELETE SET NULL,
  booking_id               UUID NULL REFERENCES public.bookings(id) ON DELETE SET NULL,
  booking_ref              TEXT NULL,
  business_id              UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  customer_id              UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  conversation_id          UUID NULL REFERENCES public.conversations(id) ON DELETE SET NULL,
  customer_name            TEXT,
  business_name            TEXT,
  item_summary             TEXT,
  reason_code              TEXT NOT NULL,
  reason_text              TEXT NOT NULL,
  total_amount             NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (total_amount >= 0),
  requested_refund_amount  NUMERIC(12, 2) NOT NULL DEFAULT 0.00 CHECK (requested_refund_amount >= 0),
  approved_refund_amount   NUMERIC(12, 2) NULL CHECK (approved_refund_amount >= 0),
  merchant_release_amount  NUMERIC(12, 2) NULL CHECK (merchant_release_amount >= 0),
  customer_evidence_urls   JSONB NOT NULL DEFAULT '[]'::jsonb,
  business_evidence_urls   JSONB NOT NULL DEFAULT '[]'::jsonb,
  business_response_text   TEXT NULL,
  business_responded_at    TIMESTAMPTZ NULL,
  status                   TEXT NOT NULL DEFAULT 'open' CHECK (
    status IN (
      'open',
      'business_responded',
      'escalated',
      'under_review',
      'resolved_refund_full',
      'resolved_refund_partial',
      'resolved_release_business',
      'withdrawn'
    )
  ),
  resolution_type          TEXT NULL CHECK (
    resolution_type IS NULL OR resolution_type IN (
      'refund_full',
      'refund_partial',
      'release_business',
      'merchant_agreed_refund',
      'customer_withdrawn'
    )
  ),
  escalated_by             UUID NULL,
  escalated_at             TIMESTAMPTZ NULL,
  moderator_id             UUID NULL,
  moderator_note           TEXT NULL,
  response_deadline_at     TIMESTAMPTZ NULL,
  resolved_at              TIMESTAMPTZ NULL,
  created_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at               TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_disputes_customer_created ON public.disputes (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_business_created ON public.disputes (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_status_created ON public.disputes (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_disputes_order_id ON public.disputes (order_id) WHERE order_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_disputes_booking_id ON public.disputes (booking_id) WHERE booking_id IS NOT NULL;

-- Prevent multiple simultaneous active disputes on the exact same order or booking
CREATE UNIQUE INDEX IF NOT EXISTS uq_active_dispute_per_order
  ON public.disputes (order_id)
  WHERE order_id IS NOT NULL AND status IN ('open', 'business_responded', 'escalated', 'under_review');

CREATE UNIQUE INDEX IF NOT EXISTS uq_active_dispute_per_booking
  ON public.disputes (booking_id)
  WHERE booking_id IS NOT NULL AND status IN ('open', 'business_responded', 'escalated', 'under_review');

-- Auto-touch updated_at
CREATE OR REPLACE FUNCTION public.fn_touch_disputes_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_disputes_updated_at ON public.disputes;
CREATE TRIGGER trg_disputes_updated_at
  BEFORE UPDATE ON public.disputes
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_touch_disputes_updated_at();

-- 3. `public.dispute_messages` Table (3-Way Mediation Room: Customer + Business + Moderator + System)
CREATE TABLE IF NOT EXISTS public.dispute_messages (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  dispute_id   UUID NOT NULL REFERENCES public.disputes(id) ON DELETE CASCADE,
  sender_id    UUID NULL,
  sender_role  TEXT NOT NULL CHECK (sender_role IN ('customer', 'business', 'moderator', 'system')),
  sender_name  TEXT NOT NULL DEFAULT 'Pengguna Ngam',
  message      TEXT NOT NULL,
  attachments  JSONB NOT NULL DEFAULT '[]'::jsonb,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_dispute_messages_dispute_created
  ON public.dispute_messages (dispute_id, created_at ASC);

-- 4. Row Level Security (RLS) for `disputes`, `dispute_messages`, and Admin Observer Access
ALTER TABLE public.disputes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dispute_messages ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Disputes participant & admin select" ON public.disputes;
  DROP POLICY IF EXISTS "Customer insert own dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Customer withdraw own dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Business staff update dispute" ON public.disputes;
  DROP POLICY IF EXISTS "Super admin manage all disputes" ON public.disputes;

  DROP POLICY IF EXISTS "Dispute messages participant & admin select" ON public.dispute_messages;
  DROP POLICY IF EXISTS "Dispute messages participant insert" ON public.dispute_messages;

  DROP POLICY IF EXISTS "Super admin observe conversations" ON public.conversations;
  DROP POLICY IF EXISTS "Super admin observe messages" ON public.messages;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

DROP POLICY IF EXISTS "Disputes participant & admin select" ON public.disputes;
CREATE POLICY "Disputes participant & admin select"
  ON public.disputes FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
    OR public.is_super_admin()
  );

DROP POLICY IF EXISTS "Customer insert own dispute" ON public.disputes;
CREATE POLICY "Customer insert own dispute"
  ON public.disputes FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = auth.uid()
  );

DROP POLICY IF EXISTS "Customer withdraw own dispute" ON public.disputes;
CREATE POLICY "Customer withdraw own dispute"
  ON public.disputes FOR UPDATE TO authenticated
  USING (customer_id = auth.uid())
  WITH CHECK (customer_id = auth.uid());

DROP POLICY IF EXISTS "Business staff update dispute" ON public.disputes;
CREATE POLICY "Business staff update dispute"
  ON public.disputes FOR UPDATE TO authenticated
  USING (
    public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  )
  WITH CHECK (
    public.is_active_staff_of(business_id)
    OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  );

DROP POLICY IF EXISTS "Super admin manage all disputes" ON public.disputes;
CREATE POLICY "Super admin manage all disputes"
  ON public.disputes FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

DROP POLICY IF EXISTS "Dispute messages participant & admin select" ON public.dispute_messages;
CREATE POLICY "Dispute messages participant & admin select"
  ON public.dispute_messages FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.disputes d
      WHERE d.id = dispute_messages.dispute_id
        AND (
          d.customer_id = auth.uid()
          OR public.is_active_staff_of(d.business_id)
          OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = d.business_id AND b.owner_user_id = auth.uid())
          OR public.is_super_admin()
        )
    )
  );

DROP POLICY IF EXISTS "Dispute messages participant insert" ON public.dispute_messages;
CREATE POLICY "Dispute messages participant insert"
  ON public.dispute_messages FOR INSERT TO authenticated
  WITH CHECK (
    (sender_id IS NULL OR sender_id = auth.uid())
    AND EXISTS (
      SELECT 1 FROM public.disputes d
      WHERE d.id = dispute_messages.dispute_id
        AND (
          (d.customer_id = auth.uid() AND sender_role = 'customer')
          OR ((public.is_active_staff_of(d.business_id) OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = d.business_id AND b.owner_user_id = auth.uid())) AND sender_role = 'business')
          OR (public.is_super_admin() AND sender_role IN ('moderator', 'system'))
        )
    )
  );

-- Observer Mode: Allow Super Admin to inspect original Customer <-> Business chats
DROP POLICY IF EXISTS "Super admin observe conversations" ON public.conversations;
CREATE POLICY "Super admin observe conversations"
  ON public.conversations FOR SELECT TO authenticated
  USING (public.is_super_admin());

DROP POLICY IF EXISTS "Super admin observe messages" ON public.messages;
CREATE POLICY "Super admin observe messages"
  ON public.messages FOR SELECT TO authenticated
  USING (public.is_super_admin());

GRANT SELECT, INSERT, UPDATE ON public.disputes TO authenticated;
GRANT SELECT, INSERT ON public.dispute_messages TO authenticated;

-- 5. RPC: Open Dispute Case (`open_dispute_case`)
CREATE OR REPLACE FUNCTION public.open_dispute_case(
  p_target_type             TEXT,
  p_order_id                UUID DEFAULT NULL,
  p_booking_id              UUID DEFAULT NULL,
  p_booking_ref             TEXT DEFAULT NULL,
  p_business_id             UUID DEFAULT NULL,
  p_reason_code             TEXT DEFAULT 'other',
  p_reason_text             TEXT DEFAULT '',
  p_requested_refund_amount NUMERIC DEFAULT NULL,
  p_evidence_urls           JSONB DEFAULT '[]'::jsonb,
  p_item_summary            TEXT DEFAULT NULL
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_customer_id   UUID := auth.uid();
  v_business_id   UUID := p_business_id;
  v_order         RECORD;
  v_booking       RECORD;
  v_booking_id    UUID := NULL;
  v_booking_ref   TEXT := p_booking_ref;
  v_existing      public.disputes;
  v_conv_id       UUID;
  v_total_amt     NUMERIC(12, 2) := 0.00;
  v_req_refund    NUMERIC(12, 2) := 0.00;
  v_cust_name     TEXT;
  v_biz_name      TEXT;
  v_owner_id      UUID;
  v_case_no       TEXT;
  v_dispute       public.disputes;
  v_meta          JSONB;
BEGIN
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Log masuk diperlukan untuk memfailkan pertikaian.';
  END IF;

  IF TRIM(COALESCE(p_reason_text, '')) = '' THEN
    RAISE EXCEPTION 'Sila nyatakan sebab pertikaian dengan jelas.';
  END IF;

  PERFORM public.ensure_user_in_public_users(v_customer_id);
  SELECT COALESCE(NULLIF(TRIM(user_name), ''), user_email, 'Pelanggan Ngam')
  INTO v_cust_name
  FROM public.users WHERE id = v_customer_id;

  IF p_target_type = 'order' THEN
    IF p_order_id IS NULL THEN
      RAISE EXCEPTION 'ID pesanan diperlukan.';
    END IF;
    SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Pesanan tidak ditemui.';
    END IF;
    IF NULLIF(to_jsonb(v_order)->>'owner_user_id', '') IS DISTINCT FROM v_customer_id::TEXT
       AND NULLIF(to_jsonb(v_order)->>'customer_id', '') IS DISTINCT FROM v_customer_id::TEXT
       AND NOT public.is_super_admin() THEN
      RAISE EXCEPTION 'Akses ditolak: Ini bukan pesanan anda.';
    END IF;
    SELECT * INTO v_existing FROM public.disputes
    WHERE order_id = p_order_id
      AND status IN ('open', 'business_responded', 'escalated', 'under_review')
    LIMIT 1;
    IF FOUND THEN
      RETURN v_existing;
    END IF;
    v_business_id := v_order.business_id;
    v_total_amt := GREATEST(0, COALESCE(v_order.total, 0));

    UPDATE public.orders
    SET status = 'disputed'
    WHERE id = p_order_id;
  ELSIF p_target_type = 'booking' THEN
    IF p_booking_id IS NOT NULL THEN
      SELECT * INTO v_booking FROM public.bookings WHERE id = p_booking_id FOR UPDATE;
    ELSIF p_booking_ref IS NOT NULL AND p_booking_ref <> '' THEN
      SELECT * INTO v_booking FROM public.bookings WHERE booking_metadata->>'booking_id' = p_booking_ref FOR UPDATE;
    END IF;

    IF FOUND THEN
      IF v_booking.customer_id IS DISTINCT FROM v_customer_id
         AND NULLIF(v_booking.booking_metadata->>'customer_auth_id', '') IS DISTINCT FROM v_customer_id::TEXT
         AND NOT public.is_super_admin() THEN
        RAISE EXCEPTION 'Akses ditolak: Ini bukan tempahan anda.';
      END IF;
      v_booking_id := v_booking.id;
      v_booking_ref := COALESCE(p_booking_ref, v_booking.booking_metadata->>'booking_id');
      SELECT * INTO v_existing FROM public.disputes
      WHERE booking_id = v_booking.id
        AND status IN ('open', 'business_responded', 'escalated', 'under_review')
      LIMIT 1;
      IF FOUND THEN
        RETURN v_existing;
      END IF;
      v_business_id := v_booking.business_id;
      v_total_amt := GREATEST(0, COALESCE(v_booking.total_price, 0));
      v_meta := CASE
        WHEN v_booking.booking_metadata IS NOT NULL AND jsonb_typeof(v_booking.booking_metadata) = 'object'
        THEN v_booking.booking_metadata
        ELSE '{}'::jsonb
      END;
      UPDATE public.bookings
      SET status = 'disputed',
          booking_metadata = v_meta || jsonb_build_object(
            'is_disputed', true,
            'dispute_type', p_reason_code,
            'dispute_reason', p_reason_text,
            'dispute_date', NOW()
          )
      WHERE id = v_booking.id;
    END IF;
  ELSE
    RAISE EXCEPTION 'Jenis pertikaian tidak sah: %', p_target_type;
  END IF;

  IF v_business_id IS NULL THEN
    RAISE EXCEPTION 'ID perniagaan diperlukan.';
  END IF;

  SELECT business_name, owner_user_id INTO v_biz_name, v_owner_id
  FROM public.businesses WHERE id = v_business_id;

  IF v_owner_id IS NOT NULL THEN
    PERFORM public.ensure_user_in_public_users(v_owner_id);
  END IF;

  v_req_refund := LEAST(
    GREATEST(COALESCE(p_requested_refund_amount, v_total_amt), 0),
    GREATEST(v_total_amt, COALESCE(p_requested_refund_amount, 0))
  );

  -- Link Customer <-> Business conversation (using real user1_id / user2_id columns) so Admin Mediator can inspect original chat logs
  SELECT c.id INTO v_conv_id
  FROM public.conversations c
  WHERE (
    (c.user1_id = v_customer_id AND (c.user2_id = v_owner_id OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = v_business_id AND tm.user_id = c.user2_id)))
    OR
    (c.user2_id = v_customer_id AND (c.user1_id = v_owner_id OR EXISTS (SELECT 1 FROM public.team_members tm WHERE tm.business_id = v_business_id AND tm.user_id = c.user1_id)))
  )
  ORDER BY c.updated_at DESC
  LIMIT 1;

  IF v_conv_id IS NULL AND v_owner_id IS NOT NULL AND v_owner_id <> v_customer_id THEN
    INSERT INTO public.conversations (
      user1_id, user2_id, updated_at
    ) VALUES (
      v_customer_id,
      v_owner_id,
      NOW()
    )
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_conv_id;

    IF v_conv_id IS NULL THEN
      SELECT id INTO v_conv_id
      FROM public.conversations
      WHERE (user1_id = v_customer_id AND user2_id = v_owner_id)
         OR (user1_id = v_owner_id AND user2_id = v_customer_id)
      ORDER BY updated_at DESC
      LIMIT 1;
    END IF;
  END IF;

  v_case_no := 'DSP-' || TO_CHAR(NOW(), 'YYMMDD') || '-' || UPPER(SUBSTRING(REPLACE(gen_random_uuid()::text, '-', ''), 1, 5));

  INSERT INTO public.disputes (
    case_number,
    target_type,
    order_id,
    booking_id,
    booking_ref,
    business_id,
    customer_id,
    conversation_id,
    customer_name,
    business_name,
    item_summary,
    reason_code,
    reason_text,
    total_amount,
    requested_refund_amount,
    customer_evidence_urls,
    status,
    response_deadline_at
  ) VALUES (
    v_case_no,
    p_target_type,
    p_order_id,
    v_booking_id,
    v_booking_ref,
    v_business_id,
    v_customer_id,
    v_conv_id,
    COALESCE(v_cust_name, 'Pelanggan Ngam'),
    COALESCE(v_biz_name, 'Peniaga Ngam'),
    COALESCE(NULLIF(TRIM(p_item_summary), ''), CASE WHEN p_target_type = 'order' THEN 'Pesanan Produk' ELSE 'Tempahan Servis' END),
    p_reason_code,
    TRIM(p_reason_text),
    v_total_amt,
    v_req_refund,
    COALESCE(p_evidence_urls, '[]'::jsonb),
    'open',
    NOW() + INTERVAL '48 hours'
  )
  RETURNING * INTO v_dispute;

  -- Post initial system & customer statement into 3-way mediation timeline
  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message, attachments
  ) VALUES
  (
    v_dispute.id,
    NULL,
    'system',
    'Ngam Dispute Center',
    'Kes pertikaian #' || v_case_no || ' dibuka. Dana pesanan/tempahan sebanyak RM ' || TO_CHAR(v_req_refund, 'FM999990.00') || ' dibekukan sementara. Pihak kedai mempunyai 48 jam untuk memberi maklum balas.',
    '[]'::jsonb
  ),
  (
    v_dispute.id,
    v_customer_id,
    'customer',
    COALESCE(v_cust_name, 'Pelanggan'),
    TRIM(p_reason_text),
    COALESCE(p_evidence_urls, '[]'::jsonb)
  );

  RETURN v_dispute;
END;
$$;

-- 6. RPC: Business Responds to Dispute (`respond_dispute_case`)
CREATE OR REPLACE FUNCTION public.respond_dispute_case(
  p_dispute_id     UUID,
  p_action         TEXT, -- 'counter', 'agree_refund', 'escalate'
  p_response_text  TEXT DEFAULT '',
  p_evidence_urls  JSONB DEFAULT '[]'::jsonb
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid           UUID := auth.uid();
  v_dispute       public.disputes;
  v_biz_name      TEXT;
  v_refund_amt    NUMERIC(12, 2);
  v_refund_cents  BIGINT;
  v_curr_cents    BIGINT;
  v_debit_cents   BIGINT;
  v_new_cents     BIGINT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF NOT public.is_active_staff_of(v_dispute.business_id)
     AND NOT EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = v_dispute.business_id AND b.owner_user_id = v_uid)
     AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pemilik atau staf kedai boleh membalas kes ini.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes pertikaian ini telah pun diselesaikan.';
  END IF;

  v_biz_name := COALESCE(v_dispute.business_name, 'Pihak Kedai');

  IF p_action = 'agree_refund' THEN
    v_refund_amt := GREATEST(0, COALESCE(v_dispute.requested_refund_amount, v_dispute.total_amount, 0));
    v_refund_cents := ROUND(v_refund_amt * 100)::bigint;

    -- Credit customer wallet
    IF v_refund_amt > 0 THEN
      UPDATE public.users
      SET user_balance = COALESCE(user_balance, 0) + v_refund_amt
      WHERE id = v_dispute.customer_id;

      INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
      VALUES (v_dispute.customer_id, 'refund', v_refund_amt, v_dispute.case_number);

      SELECT available_balance_cents INTO v_curr_cents
      FROM public.merchant_balances
      WHERE business_id = v_dispute.business_id
      FOR UPDATE;

      IF FOUND AND v_curr_cents > 0 THEN
        v_debit_cents := LEAST(v_curr_cents, v_refund_cents);
        v_new_cents := v_curr_cents - v_debit_cents;
        UPDATE public.merchant_balances
        SET available_balance_cents = v_new_cents, updated_at = NOW()
        WHERE business_id = v_dispute.business_id;

        INSERT INTO public.merchant_ledger_entries (
          business_id, entry_type, amount_cents, balance_after_cents,
          reference_type, reference_id, description, metadata
        ) VALUES (
          v_dispute.business_id, 'dispute_refund', -v_debit_cents, v_new_cents,
          v_dispute.target_type, COALESCE(v_dispute.order_id::text, v_dispute.booking_id::text, v_dispute.id::text),
          'Peniaga bersetuju refund pertikaian #' || v_dispute.case_number,
          jsonb_build_object('case_number', v_dispute.case_number, 'requested_cents', v_refund_cents)
        );
      END IF;
    END IF;

    IF v_dispute.order_id IS NOT NULL THEN
      UPDATE public.orders
      SET status = 'refunded', payment_status = 'refunded'
      WHERE id = v_dispute.order_id;
    END IF;
    IF v_dispute.booking_id IS NOT NULL THEN
      UPDATE public.bookings
      SET status = 'cancelled',
          booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
            'payment_status', 'refunded',
            'dispute_resolution', 'merchant_agreed_refund',
            'resolved_at', NOW()
          )
      WHERE id = v_dispute.booking_id;
    END IF;

    UPDATE public.disputes
    SET status = 'resolved_refund_full',
        resolution_type = 'merchant_agreed_refund',
        approved_refund_amount = v_refund_amt,
        merchant_release_amount = 0.00,
        business_response_text = COALESCE(NULLIF(TRIM(p_response_text), ''), business_response_text),
        business_responded_at = NOW(),
        resolved_at = NOW()
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message
    ) VALUES (
      p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' bersetuju dengan bayaran balik penuh RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' ke Ngam Wallet pelanggan. Kes ditutup.'
    );
    RETURN v_dispute;

  ELSIF p_action = 'escalate' THEN
    UPDATE public.disputes
    SET status = 'escalated',
        escalated_by = v_uid,
        escalated_at = NOW(),
        business_response_text = COALESCE(NULLIF(TRIM(p_response_text), ''), business_response_text),
        business_evidence_urls = COALESCE(business_evidence_urls, '[]'::jsonb) || COALESCE(p_evidence_urls, '[]'::jsonb),
        business_responded_at = COALESCE(business_responded_at, NOW())
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message
    ) VALUES (
      p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
      v_biz_name || ' telah memanggil Admin Ngam (Mediator) untuk menyemak bukti dan membuat keputusan muktamad.'
    );
    RETURN v_dispute;

  ELSE
    -- 'counter': Business submits rebuttal & evidence
    IF TRIM(COALESCE(p_response_text, '')) = '' AND jsonb_array_length(COALESCE(p_evidence_urls, '[]'::jsonb)) = 0 THEN
      RAISE EXCEPTION 'Sila masukkan penjelasan atau muat naik bukti balas.';
    END IF;

    UPDATE public.disputes
    SET status = CASE WHEN status IN ('escalated', 'under_review') THEN status ELSE 'business_responded' END,
        business_response_text = TRIM(COALESCE(p_response_text, '')),
        business_evidence_urls = COALESCE(business_evidence_urls, '[]'::jsonb) || COALESCE(p_evidence_urls, '[]'::jsonb),
        business_responded_at = NOW()
    WHERE id = p_dispute_id
    RETURNING * INTO v_dispute;

    INSERT INTO public.dispute_messages (
      dispute_id, sender_id, sender_role, sender_name, message, attachments
    ) VALUES (
      p_dispute_id,
      v_uid,
      'business',
      v_biz_name,
      COALESCE(NULLIF(TRIM(p_response_text), ''), 'Mengemukakan bukti balas pihak kedai.'),
      COALESCE(p_evidence_urls, '[]'::jsonb)
    );
    RETURN v_dispute;
  END IF;
END;
$$;

-- 7. RPC: Escalate Dispute to Admin Mediator (`escalate_dispute_case`)
CREATE OR REPLACE FUNCTION public.escalate_dispute_case(
  p_dispute_id UUID,
  p_note       TEXT DEFAULT ''
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid      UUID := auth.uid();
  v_dispute  public.disputes;
  v_actor    TEXT := 'Pengguna';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.customer_id = v_uid THEN
    v_actor := COALESCE(v_dispute.customer_name, 'Pelanggan');
  ELSIF public.is_active_staff_of(v_dispute.business_id)
     OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = v_dispute.business_id AND b.owner_user_id = v_uid) THEN
    v_actor := COALESCE(v_dispute.business_name, 'Pihak Kedai');
  ELSIF public.is_super_admin() THEN
    v_actor := 'Admin Ngam';
  ELSE
    RAISE EXCEPTION 'Akses ditolak.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes pertikaian sudah ditutup.';
  END IF;

  UPDATE public.disputes
  SET status = CASE WHEN public.is_super_admin() THEN 'under_review' ELSE 'escalated' END,
      escalated_by = COALESCE(escalated_by, v_uid),
      escalated_at = COALESCE(escalated_at, NOW())
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id, NULL, 'system', 'Ngam Dispute Center',
    v_actor || ' telah melibatkan Mediator Admin Ngam untuk semakan & keputusan rasmi.' ||
    CASE WHEN TRIM(COALESCE(p_note, '')) <> '' THEN E'\nNota: ' || TRIM(p_note) ELSE '' END
  );

  RETURN v_dispute;
END;
$$;

-- 7.5 RPC: Customer Withdraws Dispute Atomically (`withdraw_dispute_case`)
CREATE OR REPLACE FUNCTION public.withdraw_dispute_case(
  p_dispute_id UUID
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid     UUID := auth.uid();
  v_dispute public.disputes;
  v_actor   TEXT;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.customer_id IS DISTINCT FROM v_uid AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya pelanggan yang memfailkan kes boleh menarik balik pertikaian ini.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes ini telah pun ditutup.';
  END IF;

  v_actor := COALESCE(NULLIF(TRIM(v_dispute.customer_name), ''), 'Pelanggan');

  IF v_dispute.order_id IS NOT NULL THEN
    UPDATE public.orders
    SET status = CASE WHEN status = 'disputed' THEN 'completed' ELSE status END
    WHERE id = v_dispute.order_id;
  END IF;

  IF v_dispute.booking_id IS NOT NULL THEN
    UPDATE public.bookings
    SET status = CASE WHEN status = 'disputed' THEN 'completed' ELSE status END,
        booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
          'is_disputed', false,
          'dispute_resolution', 'customer_withdrawn',
          'resolved_at', NOW()
        )
    WHERE id = v_dispute.booking_id;
  END IF;

  UPDATE public.disputes
  SET status = 'withdrawn',
      resolution_type = 'customer_withdrawn',
      resolved_at = NOW()
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id,
    NULL,
    'system',
    'Ngam Dispute Center',
    v_actor || ' telah menarik balik pertikaian dan menandakan isu selesai.'
  );

  RETURN v_dispute;
END;
$$;

-- 8. RPC: Super Admin Final Adjudication ("Penentu") (`resolve_dispute_case`)
CREATE OR REPLACE FUNCTION public.resolve_dispute_case(
  p_dispute_id      UUID,
  p_decision        TEXT, -- 'refund_full', 'refund_partial', 'release_business'
  p_refund_amount   NUMERIC DEFAULT 0.00,
  p_moderator_note  TEXT DEFAULT ''
)
RETURNS public.disputes
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_admin_id      UUID := auth.uid();
  v_dispute       public.disputes;
  v_total         NUMERIC(12, 2);
  v_refund_amt    NUMERIC(12, 2) := 0.00;
  v_release_amt   NUMERIC(12, 2) := 0.00;
  v_refund_cents  BIGINT := 0;
  v_curr_cents    BIGINT := 0;
  v_debit_cents   BIGINT := 0;
  v_new_cents     BIGINT := 0;
  v_new_status    TEXT;
  v_verdict_text  TEXT;
BEGIN
  IF v_admin_id IS NULL OR NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Akses ditolak: Hanya Super Admin (Penentu Ngam) boleh membuat keputusan muktamad.';
  END IF;

  IF TRIM(COALESCE(p_moderator_note, '')) = '' THEN
    RAISE EXCEPTION 'Sila masukkan nota keputusan rasmi Admin.';
  END IF;

  SELECT * INTO v_dispute FROM public.disputes WHERE id = p_dispute_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kes pertikaian tidak ditemui.';
  END IF;

  IF v_dispute.status NOT IN ('open', 'business_responded', 'escalated', 'under_review') THEN
    RAISE EXCEPTION 'Kes ini telah pun ditutup dengan status %.', v_dispute.status;
  END IF;

  v_total := GREATEST(0, COALESCE(v_dispute.total_amount, v_dispute.requested_refund_amount, 0));

  IF p_decision = 'refund_full' THEN
    v_refund_amt := GREATEST(0, COALESCE(NULLIF(p_refund_amount, 0), v_dispute.requested_refund_amount, v_total));
    v_release_amt := GREATEST(0, v_total - v_refund_amt);
    v_new_status := 'resolved_refund_full';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Bayaran balik penuh sebanyak RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' diluluskan kepada Ngam Wallet pelanggan.';
  ELSIF p_decision = 'refund_partial' THEN
    v_refund_amt := LEAST(GREATEST(0, COALESCE(p_refund_amount, 0)), v_total);
    IF v_refund_amt <= 0 THEN
      RAISE EXCEPTION 'Jumlah refund separa mesti lebih daripada RM 0.00.';
    END IF;
    v_release_amt := GREATEST(0, v_total - v_refund_amt);
    v_new_status := 'resolved_refund_partial';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Bayaran balik separa RM ' || TO_CHAR(v_refund_amt, 'FM999990.00') || ' kepada pelanggan dan baki RM ' || TO_CHAR(v_release_amt, 'FM999990.00') || ' dilepaskan kepada pihak kedai.';
  ELSIF p_decision = 'release_business' THEN
    v_refund_amt := 0.00;
    v_release_amt := v_total;
    v_new_status := 'resolved_release_business';
    v_verdict_text := 'KEPUTUSAN MEDIATOR NGAM: Tuntutan bayaran balik ditolak. Dana RM ' || TO_CHAR(v_release_amt, 'FM999990.00') || ' dilepaskan kepada pihak kedai.';
  ELSE
    RAISE EXCEPTION 'Jenis keputusan tidak sah: %', p_decision;
  END IF;

  -- Execute wallet refund & merchant ledger entry atomically
  IF v_refund_amt > 0 THEN
    UPDATE public.users
    SET user_balance = COALESCE(user_balance, 0) + v_refund_amt
    WHERE id = v_dispute.customer_id;

    INSERT INTO public.wallet_transactions (user_id, type, amount, reference_id)
    VALUES (v_dispute.customer_id, 'refund', v_refund_amt, v_dispute.case_number);

    v_refund_cents := ROUND(v_refund_amt * 100)::bigint;
    SELECT available_balance_cents INTO v_curr_cents
    FROM public.merchant_balances
    WHERE business_id = v_dispute.business_id
    FOR UPDATE;

    IF FOUND AND v_curr_cents > 0 THEN
      v_debit_cents := LEAST(v_curr_cents, v_refund_cents);
      v_new_cents := v_curr_cents - v_debit_cents;

      UPDATE public.merchant_balances
      SET available_balance_cents = v_new_cents, updated_at = NOW()
      WHERE business_id = v_dispute.business_id;

      INSERT INTO public.merchant_ledger_entries (
        business_id, entry_type, amount_cents, balance_after_cents,
        reference_type, reference_id, description, metadata
      ) VALUES (
        v_dispute.business_id, 'dispute_refund', -v_debit_cents, v_new_cents,
        v_dispute.target_type, COALESCE(v_dispute.order_id::text, v_dispute.booking_id::text, v_dispute.id::text),
        'Potongan keputusan pertikaian #' || v_dispute.case_number || ' oleh Super Admin',
        jsonb_build_object(
          'case_number', v_dispute.case_number,
          'decision', p_decision,
          'refund_cents', v_refund_cents,
          'moderator_id', v_admin_id
        )
      );
    END IF;
  END IF;

  -- Sync linked Order / Booking final state
  IF v_dispute.order_id IS NOT NULL THEN
    UPDATE public.orders
    SET status = CASE
          WHEN p_decision = 'refund_full' THEN 'refunded'
          ELSE 'completed'
        END,
        payment_status = CASE
          WHEN p_decision = 'refund_full' THEN 'refunded'
          WHEN p_decision = 'refund_partial' THEN 'partial_refund'
          ELSE payment_status
        END
    WHERE id = v_dispute.order_id;
  END IF;

  IF v_dispute.booking_id IS NOT NULL THEN
    UPDATE public.bookings
    SET status = CASE
          WHEN p_decision = 'refund_full' THEN 'cancelled'
          ELSE 'completed'
        END,
        booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
          'dispute_resolution', p_decision,
          'approved_refund_amount', v_refund_amt,
          'moderator_note', TRIM(p_moderator_note),
          'resolved_at', NOW(),
          'payment_status', CASE
            WHEN p_decision = 'refund_full' THEN 'refunded'
            WHEN p_decision = 'refund_partial' THEN 'partial_refund'
            ELSE COALESCE(booking_metadata->>'payment_status', 'paid')
          END
        )
    WHERE id = v_dispute.booking_id;
  END IF;

  UPDATE public.disputes
  SET status = v_new_status,
      resolution_type = p_decision,
      approved_refund_amount = v_refund_amt,
      merchant_release_amount = v_release_amt,
      moderator_id = v_admin_id,
      moderator_note = TRIM(p_moderator_note),
      resolved_at = NOW()
  WHERE id = p_dispute_id
  RETURNING * INTO v_dispute;

  INSERT INTO public.dispute_messages (
    dispute_id, sender_id, sender_role, sender_name, message
  ) VALUES (
    p_dispute_id,
    NULL,
    'system',
    'Ngam Dispute Center',
    v_verdict_text || E'\nAlasan Admin: ' || TRIM(p_moderator_note)
  );

  RETURN v_dispute;
END;
$$;

REVOKE ALL ON FUNCTION public.open_dispute_case(TEXT, UUID, UUID, TEXT, UUID, TEXT, TEXT, NUMERIC, JSONB, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.open_dispute_case(TEXT, UUID, UUID, TEXT, UUID, TEXT, TEXT, NUMERIC, JSONB, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.respond_dispute_case(UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.respond_dispute_case(UUID, TEXT, TEXT, JSONB) TO authenticated;

REVOKE ALL ON FUNCTION public.escalate_dispute_case(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.escalate_dispute_case(UUID, TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.withdraw_dispute_case(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.withdraw_dispute_case(UUID) TO authenticated;

REVOKE ALL ON FUNCTION public.resolve_dispute_case(UUID, TEXT, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_dispute_case(UUID, TEXT, NUMERIC, TEXT) TO authenticated;

-- 9. Enable Realtime for live 3-way mediation chat & case updates
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'disputes'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.disputes;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND tablename = 'dispute_messages'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dispute_messages;
  END IF;
EXCEPTION WHEN OTHERS THEN NULL; END $$;
-- [bootstrap] stripped top-level COMMIT;
-- <<< END: Ngam/supabase/migrations/20261118_dispute_mediation_system.sql >>>


-- >>> START: Ngam/supabase/migrations/20261118_help_center_support_tickets.sql <<<
-- =============================================================================
-- Help Center, Bug Reports & Feedback Tickets (Ngam, Ngam Business & Ngam Admin)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.support_tickets (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_code     TEXT UNIQUE NOT NULL,
  user_id         UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  business_id     UUID NULL REFERENCES public.businesses(id) ON DELETE SET NULL,
  source_app      TEXT NOT NULL DEFAULT 'ngam'
                    CHECK (source_app IN ('ngam', 'ngam_business', 'ngam_admin')),
  reporter_name   TEXT NOT NULL DEFAULT '',
  reporter_email  TEXT NOT NULL DEFAULT '',
  reporter_phone  TEXT NULL,
  category        TEXT NOT NULL DEFAULT 'bug'
                    CHECK (category IN ('bug', 'feature', 'order_issue', 'payment', 'account', 'hardware', 'other')),
  priority        TEXT NOT NULL DEFAULT 'normal'
                    CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  subject         TEXT NOT NULL,
  description     TEXT NOT NULL,
  attachment_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
  app_version     TEXT NULL,
  platform        TEXT NULL,
  device_info     TEXT NULL,
  status          TEXT NOT NULL DEFAULT 'open'
                    CHECK (status IN ('open', 'in_progress', 'resolved', 'closed')),
  admin_reply     TEXT NULL,
  replied_by      UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  replied_at      TIMESTAMPTZ NULL,
  resolved_at     TIMESTAMPTZ NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_support_tickets_user_created
  ON public.support_tickets (user_id, created_at DESC)
  WHERE user_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_support_tickets_business_created
  ON public.support_tickets (business_id, created_at DESC)
  WHERE business_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_support_tickets_status_created
  ON public.support_tickets (status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_support_tickets_source_app
  ON public.support_tickets (source_app, created_at DESC);

-- Auto-update updated_at timestamp trigger
CREATE OR REPLACE FUNCTION public.fn_touch_support_tickets_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at := timezone('utc'::text, now());
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_support_tickets_updated_at ON public.support_tickets;
CREATE TRIGGER trg_support_tickets_updated_at
  BEFORE UPDATE ON public.support_tickets
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_touch_support_tickets_updated_at();

-- Enable Row-Level Security
ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
  DROP POLICY IF EXISTS "Users can view own support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Authenticated users can submit support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Guests can submit anonymous support tickets" ON public.support_tickets;
  DROP POLICY IF EXISTS "Super admins manage all support tickets" ON public.support_tickets;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 1. Reporter, active staff of the business, and super_admins can SELECT
DROP POLICY IF EXISTS "Users can view own support tickets" ON public.support_tickets;
CREATE POLICY "Users can view own support tickets"
  ON public.support_tickets FOR SELECT TO authenticated
  USING (
    auth.uid() = user_id
    OR (
      business_id IS NOT NULL AND (
        EXISTS (
          SELECT 1 FROM public.businesses b
          WHERE b.id = support_tickets.business_id
            AND b.owner_user_id = auth.uid()
        )
        OR EXISTS (
          SELECT 1 FROM public.team_members tm
          WHERE tm.business_id = support_tickets.business_id
            AND tm.user_id = auth.uid()
            AND tm.status = 'active'
        )
      )
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 2. Authenticated users can INSERT their own tickets
DROP POLICY IF EXISTS "Authenticated users can submit support tickets" ON public.support_tickets;
CREATE POLICY "Authenticated users can submit support tickets"
  ON public.support_tickets FOR INSERT TO authenticated
  WITH CHECK (
    user_id IS NULL OR auth.uid() = user_id
  );

-- 3. Guests (pre-login / unsigned) can INSERT anonymous tickets with contact info
DROP POLICY IF EXISTS "Guests can submit anonymous support tickets" ON public.support_tickets;
CREATE POLICY "Guests can submit anonymous support tickets"
  ON public.support_tickets FOR INSERT TO anon
  WITH CHECK (
    user_id IS NULL
  );

-- 4. Super Admins have full control (SELECT, INSERT, UPDATE, DELETE)
DROP POLICY IF EXISTS "Super admins manage all support tickets" ON public.support_tickets;
CREATE POLICY "Super admins manage all support tickets"
  ON public.support_tickets FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

GRANT SELECT, INSERT ON public.support_tickets TO authenticated;
GRANT UPDATE, DELETE ON public.support_tickets TO authenticated;
GRANT INSERT ON public.support_tickets TO anon;

-- Enable Supabase Realtime so Admin & Users see ticket updates immediately
DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'support_tickets'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.support_tickets;
  END IF;
EXCEPTION WHEN OTHERS THEN NULL; END $$;
-- <<< END: Ngam/supabase/migrations/20261118_help_center_support_tickets.sql >>>


-- >>> START: Ngam/supabase/migrations/20261120_product_gallery_and_video.sql <<<
-- =========================================================================================
-- NGAM ECOSYSTEM: MULTI-IMAGE GALLERY & PRODUCT VIDEO SUPPORT (SHOPEE-STYLE)
-- Date: 2026-11-20
-- Systems: Ngam Business (Merchant Upload) | Ngam (Customer Product Detail Carousel & Video)
-- Idempotent migration: safe to run multiple times in Supabase SQL Editor.
-- =========================================================================================
-- [bootstrap] stripped top-level BEGIN;
ALTER TABLE public.business_products
  ADD COLUMN IF NOT EXISTS image_urls JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS video_url TEXT;

-- Backfill existing products that only have single `image_url`
UPDATE public.business_products
SET image_urls = jsonb_build_array(image_url)
WHERE image_url IS NOT NULL
  AND TRIM(image_url) <> ''
  AND (
    image_urls IS NULL
    OR jsonb_typeof(image_urls) <> 'array'
    OR jsonb_array_length(image_urls) = 0
  );
-- [bootstrap] stripped top-level COMMIT;
-- <<< END: Ngam/supabase/migrations/20261120_product_gallery_and_video.sql >>>


-- >>> START: Ngam/supabase/migrations/20261123_audit_logs_and_triggers.sql <<<
-- =============================================================================
-- NGAM ECOSYSTEM — TAMPER-RESISTANT AUDIT TRAILS & AUTO-TRIGGERS
-- File: supabase/migrations/20261123_audit_logs_and_triggers.sql
--
-- Menyediakan:
--  1. Jadual `public.audit_logs` (append-only, kalis ubah suai)
--  2. Indeks pantas mengikut `business_id`, `severity`, `action`, `created_at`
--  3. Polisi RLS ketat (Pemilik, Staf Aktif & Super Admin sahaja; TIADA UPDATE/DELETE)
--  4. Auto-Trigger pangkalan data untuk perubahan kritikal pada `orders`,
--     `business_products`, dan `bookings` (dengan anti-duplikasi 5 saat)
--  5. Rekod pengaktifan permulaan bagi perniagaan sedia ada
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  actor_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  actor_name TEXT NOT NULL DEFAULT 'System',
  actor_email TEXT,
  actor_role TEXT NOT NULL DEFAULT 'staff',
  action TEXT NOT NULL,
  severity TEXT NOT NULL DEFAULT 'info' CHECK (severity IN ('info', 'warning', 'critical')),
  target_type TEXT,
  target_id TEXT,
  description TEXT NOT NULL,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_created
  ON public.audit_logs (business_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_severity
  ON public.audit_logs (business_id, severity, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_audit_logs_biz_action
  ON public.audit_logs (business_id, action);

-- ── 2. Tamper-Resistant Row Level Security (Append-Only) ─────────────────────

ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- Sekat sebarang cubaan UPDATE atau DELETE oleh klien biasa/staf
REVOKE UPDATE, DELETE ON public.audit_logs FROM anon, authenticated;
GRANT SELECT, INSERT ON public.audit_logs TO authenticated;

DROP POLICY IF EXISTS "Business owner and staff can view own audit logs" ON public.audit_logs;
CREATE POLICY "Business owner and staff can view own audit logs"
  ON public.audit_logs
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = audit_logs.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = audit_logs.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(LOWER(tm.status), 'active') <> 'inactive'
    )
    OR EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('super_admin', 'admin')
    )
  );

DROP POLICY IF EXISTS "Business owner and staff can insert own audit logs" ON public.audit_logs;
CREATE POLICY "Business owner and staff can insert own audit logs"
  ON public.audit_logs
  FOR INSERT
  TO authenticated
  WITH CHECK (
    (actor_user_id IS NULL OR actor_user_id = auth.uid())
    AND (
      EXISTS (
        SELECT 1 FROM public.businesses b
        WHERE b.id = audit_logs.business_id
          AND b.owner_user_id = auth.uid()
      )
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.business_id = audit_logs.business_id
          AND tm.user_id = auth.uid()
          AND COALESCE(LOWER(tm.status), 'active') <> 'inactive'
      )
      OR EXISTS (
        SELECT 1 FROM public.users u
        WHERE u.id = auth.uid()
          AND LOWER(COALESCE(u.role, '')) IN ('super_admin', 'admin')
      )
    )
  );

-- ── 3. Helper Function: Insert Audit Entry Safely (Anti-Duplicate 5s) ────────

CREATE OR REPLACE FUNCTION public._record_system_audit_log(
  p_business_id UUID,
  p_action TEXT,
  p_severity TEXT,
  p_target_type TEXT,
  p_target_id TEXT,
  p_description TEXT,
  p_metadata JSONB DEFAULT '{}'::jsonb
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_actor_name TEXT := 'System';
  v_actor_email TEXT := NULL;
  v_actor_role TEXT := 'system';
  v_is_owner BOOLEAN := FALSE;
BEGIN
  IF p_business_id IS NULL THEN
    RETURN;
  END IF;

  -- Elak log berganda jika aplikasi sudah pun merekodkan tindakan yang sama dalam 5 saat terakhir
  IF p_target_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.audit_logs al
    WHERE al.business_id = p_business_id
      AND al.target_id = p_target_id
      AND al.action = p_action
      AND al.created_at > NOW() - INTERVAL '5 seconds'
  ) THEN
    RETURN;
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT
      COALESCE(NULLIF(TRIM(u.user_name), ''), SPLIT_PART(COALESCE(u.user_email, ''), '@', 1), 'Staff'),
      u.user_email
    INTO v_actor_name, v_actor_email
    FROM public.users u
    WHERE u.id = v_uid
    LIMIT 1;

    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = p_business_id AND b.owner_user_id = v_uid
    ) INTO v_is_owner;

    IF v_is_owner THEN
      v_actor_role := 'tenant_admin';
    ELSE
      SELECT COALESCE(NULLIF(TRIM(tm.role), ''), 'staff')
      INTO v_actor_role
      FROM public.team_members tm
      WHERE tm.business_id = p_business_id AND tm.user_id = v_uid
      LIMIT 1;
      IF v_actor_role IS NULL THEN
        v_actor_role := 'staff';
      END IF;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (
    business_id,
    actor_user_id,
    actor_name,
    actor_email,
    actor_role,
    action,
    severity,
    target_type,
    target_id,
    description,
    metadata
  ) VALUES (
    p_business_id,
    v_uid,
    COALESCE(NULLIF(TRIM(v_actor_name), ''), 'System'),
    v_actor_email,
    COALESCE(NULLIF(TRIM(v_actor_role), ''), 'system'),
    p_action,
    CASE WHEN p_severity IN ('info', 'warning', 'critical') THEN p_severity ELSE 'info' END,
    p_target_type,
    p_target_id,
    p_description,
    COALESCE(p_metadata, '{}'::jsonb)
  );
EXCEPTION WHEN OTHERS THEN
  -- Jangan sesekali menyekat transaksi utama sekiranya log audit gagal
  NULL;
END;
$$;

-- ── 4. Automatic Critical Triggers (Orders, Products, Bookings) ──────────────

CREATE OR REPLACE FUNCTION public.trg_audit_orders_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_st TEXT := LOWER(COALESCE(OLD.status, ''));
  v_new_st TEXT := LOWER(COALESCE(NEW.status, ''));
  v_old_pay TEXT := LOWER(COALESCE(OLD.payment_status, ''));
  v_new_pay TEXT := LOWER(COALESCE(NEW.payment_status, ''));
  v_short TEXT := UPPER(LEFT(NEW.id::TEXT, 8));
  v_changes JSONB := '[]'::jsonb;
BEGIN
  IF v_new_st = 'cancelled' AND v_old_st <> 'cancelled' THEN
    v_changes := v_changes || jsonb_build_object(
      'field', 'status',
      'label', 'Status',
      'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')),
      'to', 'CANCELLED'
    );
    IF v_new_pay IS DISTINCT FROM v_old_pay AND v_new_pay <> '' THEN
      v_changes := v_changes || jsonb_build_object(
        'field', 'payment_status',
        'label', 'Status Bayaran',
        'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_pay, ''), 'unpaid'), '_', ' ')),
        'to', UPPER(REPLACE(v_new_pay, '_', ' '))
      );
    END IF;
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      'ORDER_CANCELLED',
      CASE WHEN v_new_pay IN ('refunded', 'refund_pending') THEN 'critical' ELSE 'warning' END,
      'order',
      NEW.id::TEXT,
      format('Pesanan #%s dibatalkan (RM %s).', v_short, TO_CHAR(COALESCE(NEW.total, 0), 'FM999999990.00')),
      jsonb_build_object(
        'target_label', v_short,
        'order_ref', v_short,
        'changes', v_changes,
        'details', jsonb_build_object('total', COALESCE(NEW.total, 0))
      )
    );
  ELSIF v_new_pay IN ('refunded', 'refund_pending') AND v_old_pay NOT IN ('refunded', 'refund_pending') THEN
    v_changes := jsonb_build_array(
      jsonb_build_object(
        'field', 'payment_status',
        'label', 'Status Bayaran',
        'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_pay, ''), 'paid'), '_', ' ')),
        'to', UPPER(REPLACE(v_new_pay, '_', ' '))
      )
    );
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      'ORDER_REFUNDED',
      'critical',
      'order',
      NEW.id::TEXT,
      format('Status bayaran pesanan #%s ditukar kepada %s (RM %s).', v_short, UPPER(REPLACE(v_new_pay, '_', ' ')), TO_CHAR(COALESCE(NEW.total, 0), 'FM999999990.00')),
      jsonb_build_object(
        'target_label', v_short,
        'order_ref', v_short,
        'changes', v_changes,
        'details', jsonb_build_object('total', COALESCE(NEW.total, 0))
      )
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_orders_critical ON public.orders;
CREATE TRIGGER trg_audit_orders_critical
  AFTER UPDATE ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_orders_critical_fn();

CREATE OR REPLACE FUNCTION public.trg_audit_products_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_price TEXT;
  v_new_price TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public._record_system_audit_log(
      OLD.business_id,
      'PRODUCT_DELETED',
      'critical',
      'product',
      OLD.id::TEXT,
      format('Item "%s" telah dipadam daripada katalog.', COALESCE(OLD.name, 'Item')),
      jsonb_build_object(
        'target_label', COALESCE(OLD.name, 'Item'),
        'details', jsonb_build_object(
          'name', COALESCE(OLD.name, 'Item'),
          'price', COALESCE(OLD.price, 0)
        )
      )
    );
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.price IS DISTINCT FROM NEW.price THEN
      v_old_price := 'RM ' || TO_CHAR(COALESCE(OLD.price, 0), 'FM999999990.00');
      v_new_price := 'RM ' || TO_CHAR(COALESCE(NEW.price, 0), 'FM999999990.00');
      PERFORM public._record_system_audit_log(
        NEW.business_id,
        'PRODUCT_PRICE_CHANGED',
        'warning',
        'product',
        NEW.id::TEXT,
        format('Harga "%s" diubah: Harga Jualan (%s → %s).', COALESCE(NEW.name, 'Item'), v_old_price, v_new_price),
        jsonb_build_object(
          'target_label', COALESCE(NEW.name, 'Item'),
          'changes', jsonb_build_array(
            jsonb_build_object(
              'field', 'price',
              'label', 'Harga Jualan',
              'from', v_old_price,
              'to', v_new_price
            )
          )
        )
      );
    END IF;
    RETURN NEW;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_products_critical ON public.business_products;
CREATE TRIGGER trg_audit_products_critical
  AFTER UPDATE OR DELETE ON public.business_products
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_products_critical_fn();

CREATE OR REPLACE FUNCTION public.trg_audit_bookings_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_old_st TEXT := LOWER(COALESCE(OLD.status, ''));
  v_new_st TEXT := LOWER(COALESCE(NEW.status, ''));
  v_ref TEXT := COALESCE(
    NULLIF(TRIM(NEW.booking_metadata->>'booking_id'), ''),
    NULLIF(TRIM(NEW.booking_metadata->>'short_ref'), ''),
    UPPER(LEFT(NEW.id::TEXT, 8))
  );
BEGIN
  IF v_new_st IN ('cancelled', 'disputed') AND v_old_st <> v_new_st THEN
    PERFORM public._record_system_audit_log(
      NEW.business_id,
      CASE WHEN v_new_st = 'disputed' THEN 'BOOKING_DISPUTED' ELSE 'BOOKING_CANCELLED' END,
      CASE WHEN v_new_st = 'disputed' THEN 'critical' ELSE 'warning' END,
      'booking',
      NEW.id::TEXT,
      format('Tempahan #%s: Status (%s → %s).', v_ref, UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')), UPPER(REPLACE(v_new_st, '_', ' '))),
      jsonb_build_object(
        'target_label', v_ref,
        'booking_ref', v_ref,
        'changes', jsonb_build_array(
          jsonb_build_object(
            'field', 'status',
            'label', 'Status',
            'from', UPPER(REPLACE(COALESCE(NULLIF(v_old_st, ''), 'pending'), '_', ' ')),
            'to', UPPER(REPLACE(v_new_st, '_', ' '))
          )
        )
      )
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_bookings_critical ON public.bookings;
CREATE TRIGGER trg_audit_bookings_critical
  AFTER UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_bookings_critical_fn();

-- ── 5. Seed Initial Audit Activation Record for Existing Businesses ──────────

INSERT INTO public.audit_logs (
  business_id,
  actor_user_id,
  actor_name,
  actor_role,
  action,
  severity,
  target_type,
  description,
  metadata
)
SELECT
  b.id,
  b.owner_user_id,
  'Ngam Security',
  'system',
  'SECURITY_AUDIT_INIT',
  'info',
  'system',
  'Sistem Jejak Audit & Keselamatan kalis ubah suai telah diaktifkan.',
  jsonb_build_object('source', 'migration_20261123')
FROM public.businesses b
WHERE NOT EXISTS (
  SELECT 1 FROM public.audit_logs al WHERE al.business_id = b.id
);
-- <<< END: Ngam/supabase/migrations/20261123_audit_logs_and_triggers.sql >>>


-- >>> START: Ngam/supabase/migrations/20261123_business_3layer_taxonomy.sql <<<
-- ==============================================================================
-- BUSINESS: 3-LAYER TAXONOMY CATEGORY GROUP & BOOKING MODE
-- Tarikh : 2026-11-23
-- Fail   : 20261123_business_3layer_taxonomy.sql
-- Description: Implements the clean 3-Layer Business Taxonomy on public.businesses:
--   1. category_group : Top-level discovery pillar (fnb, retail, beauty, stay,
--                       automotive, home_services, health, sports, pets,
--                       education, professional)
--   2. business_type  : Specific sub-type (restaurant, cafe_bakery, food_stall,
--                       kedai_makan, hotel, homestay, chalet, roomstay, resort,
--                       glamping, pet_hotel, barbershop, etc.)
--   3. booking_mode   : Operational booking engine ('none' | 'time_slot' | 'overnight')
-- Also backfills existing rows safely and relaxes business_industry check.
-- ==============================================================================

-- 1. Add the 3 structured columns (idempotent)
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS category_group TEXT,
  ADD COLUMN IF NOT EXISTS business_type  TEXT,
  ADD COLUMN IF NOT EXISTS booking_mode   TEXT DEFAULT 'none';

-- 2. Add CHECK constraint for booking_mode
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'businesses_booking_mode_check'
  ) THEN
    ALTER TABLE public.businesses DROP CONSTRAINT businesses_booking_mode_check;
  END IF;

  ALTER TABLE public.businesses
    ADD CONSTRAINT businesses_booking_mode_check
    CHECK (booking_mode IS NULL OR booking_mode IN ('none', 'time_slot', 'overnight'));
END $$;

-- 3. Relax business_industry CHECK constraint to support all top-level groups + legacy values
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'businesses_business_industry_check'
  ) THEN
    ALTER TABLE public.businesses DROP CONSTRAINT businesses_business_industry_check;
  END IF;

  ALTER TABLE public.businesses
    ADD CONSTRAINT businesses_business_industry_check
    CHECK (
      business_industry IS NULL OR business_industry IN (
        -- Legacy core 4 pillars
        'fnb', 'barber', 'retail', 'services',
        -- Extended category groups
        'stay', 'hospitality', 'beauty', 'pets', 'automotive',
        'home_services', 'sports', 'health', 'education', 'professional',
        -- Legacy granular values
        'restaurant', 'cafe', 'barbershop', 'salon', 'minimarket', 'hotel', 'homestay'
      )
    );
END $$;

-- 4. Backfill business_type from business_settings.operating_hours->>'business_type' if present
UPDATE public.businesses b
SET business_type = LOWER(TRIM(bs.operating_hours->>'business_type'))
FROM public.business_settings bs
WHERE bs.business_id = b.id
  AND (b.business_type IS NULL OR TRIM(b.business_type) = '')
  AND bs.operating_hours ? 'business_type'
  AND NULLIF(TRIM(bs.operating_hours->>'business_type'), '') IS NOT NULL;

-- 5. Fallback backfill business_type from business_industry / business_name
UPDATE public.businesses
SET business_type = CASE
  WHEN LOWER(COALESCE(business_name, '')) ~ '(hotel kucing|cat hotel|pet hotel|asrama kucing|cattery)' THEN 'pet_hotel'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(grooming|dandanan haiwan|spa kucing)' THEN 'pet_grooming'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(homestay)' THEN 'homestay'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(chalet)' THEN 'chalet'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(roomstay)' THEN 'roomstay'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(resort)' THEN 'resort'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(glamping)' THEN 'glamping'
  WHEN LOWER(COALESCE(business_name, '')) ~ '(hotel|motel|lodge|villa)' THEN 'hotel'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('fnb', 'restaurant') THEN 'restaurant'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('cafe', 'bakery') THEN 'cafe_bakery'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('barber', 'barbershop') THEN 'barbershop'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('salon', 'beauty') THEN 'muslimah_salon'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('retail', 'minimarket') THEN 'minimarket'
  WHEN LOWER(COALESCE(business_industry, '')) = 'pets' THEN 'pet_hotel'
  WHEN LOWER(COALESCE(business_industry, '')) IN ('stay', 'hospitality') THEN 'hotel'
  ELSE 'home_cleaning'
END
WHERE business_type IS NULL OR TRIM(business_type) = '';

-- 6. Backfill category_group from business_type
UPDATE public.businesses
SET category_group = CASE
  WHEN business_type IN ('restaurant', 'cafe_bakery', 'food_stall', 'kedai_makan', 'food_truck', 'catering', 'dessert_drinks') THEN 'fnb'
  WHEN business_type IN ('hotel', 'homestay', 'chalet', 'roomstay', 'resort', 'glamping') THEN 'stay'
  WHEN business_type IN ('minimarket', 'fresh_market', 'florist', 'boutique_fashion', 'jewelry_gold') THEN 'retail'
  WHEN business_type IN ('barbershop', 'muslimah_salon', 'spa_massage', 'nail_lash', 'aesthetic_clinic') THEN 'beauty'
  WHEN business_type IN ('carwash', 'detailing', 'workshop', 'tyre_battery', 'tint_accessories', 'motorcycle_shop') THEN 'automotive'
  WHEN business_type IN ('aircond_service', 'home_cleaning', 'plumbing_electric', 'laundry_dobi', 'renovation_contractor', 'pest_control') THEN 'home_services'
  WHEN business_type IN ('medical_clinic', 'dental_clinic', 'physiotherapy', 'optical_shop', 'pharmacy', 'acupuncture_hijama') THEN 'health'
  WHEN business_type IN ('badminton_court', 'pickleball_court', 'fitness_gym', 'yoga_pilates', 'swimming_academy') THEN 'sports'
  WHEN business_type IN ('pet_hotel', 'pet_grooming', 'pet_clinic', 'pet_shop', 'pet_cafe') THEN 'pets'
  WHEN business_type IN ('tuition_center', 'quran_class', 'kindergarten_daycare', 'music_art', 'driving_school') THEN 'education'
  WHEN business_type IN ('photography_studio', 'printing_banner', 'gadget_repair', 'coworking_space', 'event_hall') THEN 'professional'
  WHEN LOWER(COALESCE(business_industry, '')) = 'fnb' THEN 'fnb'
  WHEN LOWER(COALESCE(business_industry, '')) = 'barber' THEN 'beauty'
  WHEN LOWER(COALESCE(business_industry, '')) = 'retail' THEN 'retail'
  ELSE 'home_services'
END
WHERE category_group IS NULL OR TRIM(category_group) = '';

-- 7. Backfill booking_mode ('none' | 'time_slot' | 'overnight') from business_type
UPDATE public.businesses
SET booking_mode = CASE
  WHEN business_type IN ('hotel', 'homestay', 'chalet', 'roomstay', 'resort', 'glamping', 'pet_hotel') THEN 'overnight'
  WHEN business_type IN (
    'barbershop', 'muslimah_salon', 'spa_massage', 'nail_lash', 'aesthetic_clinic',
    'carwash', 'detailing', 'workshop', 'tyre_battery', 'tint_accessories', 'motorcycle_shop',
    'aircond_service', 'home_cleaning', 'plumbing_electric', 'renovation_contractor', 'pest_control',
    'medical_clinic', 'dental_clinic', 'physiotherapy', 'acupuncture_hijama',
    'badminton_court', 'pickleball_court', 'fitness_gym', 'yoga_pilates', 'swimming_academy',
    'pet_grooming', 'pet_clinic',
    'tuition_center', 'quran_class', 'kindergarten_daycare', 'music_art', 'driving_school',
    'photography_studio', 'gadget_repair', 'coworking_space', 'event_hall',
    'restaurant', 'catering', 'pet_cafe'
  ) THEN 'time_slot'
  ELSE 'none'
END
WHERE booking_mode IS NULL OR TRIM(booking_mode) = '' OR booking_mode = 'none';

-- 8. Performance indexes for customer discovery & filtering
CREATE INDEX IF NOT EXISTS idx_businesses_category_group ON public.businesses (category_group);
CREATE INDEX IF NOT EXISTS idx_businesses_business_type  ON public.businesses (business_type);
CREATE INDEX IF NOT EXISTS idx_businesses_booking_mode   ON public.businesses (booking_mode);
-- <<< END: Ngam/supabase/migrations/20261123_business_3layer_taxonomy.sql >>>


-- >>> START: Ngam/supabase/migrations/20261125_atomic_stock_deduction_and_restore.sql <<<
-- ==============================================================================
-- INVENTORY: ATOMIC STOCK DEDUCTION & AUTO RESTORE TRIGGER
-- Tarikh : 2026-11-25
-- Fail   : 20261125_atomic_stock_deduction_and_restore.sql
-- Purpose:
--   Fixes the critical inventory stock bug where customer purchases in Ngam
--   failed to deduct `business_products.stock` due to RLS ("Owners manage
--   products"), Web same-tab redirects bypassing client-side code, and lack of
--   idempotent tracking on cancellations/refunds.
--
-- Features:
--   1. Adds `stock_deducted` and `stock_restored` boolean flags to `public.orders`.
--   2. Atomic `SECURITY DEFINER` RPC `public.deduct_order_stock(p_order_id UUID)`
--      with row-level `FOR UPDATE` locking (prevents race conditions & double
--      deduction across client, POS, webhook, and DB triggers).
--   3. Atomic `SECURITY DEFINER` RPC `public.restore_order_stock(p_order_id UUID)`
--      that ONLY restores stock if `stock_deducted = TRUE AND stock_restored = FALSE`
--      (prevents stock inflation when cancelling unpaid/never-deducted orders).
--   4. Automatic `AFTER UPDATE` trigger on `public.orders` so:
--      - Marking an order `payment_status = 'paid'` ALWAYS deducts stock.
--      - Marking an order `status = 'cancelled'` ALWAYS restores deducted stock.
-- ==============================================================================

-- 1. Idempotency tracking columns on public.orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS stock_deducted BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS stock_restored BOOLEAN NOT NULL DEFAULT FALSE;

-- 2. Atomic SECURITY DEFINER stock deduction RPC
CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_new_stock INTEGER;
  v_deducted_items INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  -- Lock the order row so concurrent calls (client + webhook + trigger) serialize cleanly
  SELECT id, status, payment_status, stock_deducted
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  IF COALESCE(v_order.stock_deducted, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_deducted', true);
  END IF;

  IF LOWER(COALESCE(v_order.status, '')) = 'cancelled' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_cancelled');
  END IF;

  -- Aggregate quantities per product_id in case same product appears on multiple order_items lines
  FOR v_item IN
    SELECT oi.product_id, SUM(GREATEST(0, COALESCE(oi.quantity, 0)))::INTEGER AS total_qty
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_qty <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      v_new_stock := GREATEST(0, COALESCE(v_cur_stock, 0) - v_item.total_qty);
      UPDATE public.business_products
      SET stock = v_new_stock
      WHERE id = v_item.product_id;
      v_deducted_items := v_deducted_items + 1;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_deducted = TRUE,
      stock_restored = FALSE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'deducted_products', v_deducted_items
  );
END;
$$;

-- 3. Atomic SECURITY DEFINER stock restoration RPC (on cancel / void / refund)
CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_restored_items INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, stock_deducted, stock_restored
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  -- Strictly restore ONLY if stock was actually deducted and not yet restored
  IF COALESCE(v_order.stock_deducted, FALSE) = FALSE THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'never_deducted');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  FOR v_item IN
    SELECT oi.product_id, SUM(GREATEST(0, COALESCE(oi.quantity, 0)))::INTEGER AS total_qty
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_qty <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      UPDATE public.business_products
      SET stock = GREATEST(0, COALESCE(v_cur_stock, 0) + v_item.total_qty)
      WHERE id = v_item.product_id;
      v_restored_items := v_restored_items + 1;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_restored = TRUE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'restored_products', v_restored_items
  );
END;
$$;

-- 4. Grant execution rights to authenticated users (customers & merchants) and service_role
REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;

-- 5. Automatic server-side trigger on public.orders for paid & cancelled transitions
CREATE OR REPLACE FUNCTION public.fn_orders_auto_stock_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Auto-deduct when order transitions to paid (covers CHIP webhook, Web redirect, Pay Later)
  IF LOWER(COALESCE(NEW.payment_status, '')) = 'paid'
     AND LOWER(COALESCE(NEW.status, '')) <> 'cancelled'
     AND COALESCE(NEW.stock_deducted, FALSE) = FALSE THEN
    PERFORM public.deduct_order_stock(NEW.id);
  END IF;

  -- Auto-restore when order transitions to cancelled (covers customer cancel, merchant cancel, void, expiry)
  IF LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) <> 'cancelled'
     AND COALESCE(NEW.stock_deducted, FALSE) = TRUE
     AND COALESCE(NEW.stock_restored, FALSE) = FALSE THEN
    PERFORM public.restore_order_stock(NEW.id);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_auto_stock_sync ON public.orders;
CREATE TRIGGER trg_orders_auto_stock_sync
  AFTER UPDATE OF status, payment_status ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_auto_stock_sync();
-- <<< END: Ngam/supabase/migrations/20261125_atomic_stock_deduction_and_restore.sql >>>


-- >>> START: Ngam/supabase/migrations/20261126_easyparcel_integration.sql <<<
-- ==============================================================================
-- BUSINESS: EASYPARCEL LOGISTICS INTEGRATION & ORDER SHIPMENTS
-- Tarikh : 2026-11-26
-- Fail   : 20261126_easyparcel_integration.sql
-- ==============================================================================

-- 1. Jadual Konfigurasi Integrasi Perniagaan (Boleh diguna semula untuk EasyParcel, Lalamove, WhatsApp, Webhooks, dll.)
CREATE TABLE IF NOT EXISTS public.business_integrations (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id    UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  provider       TEXT NOT NULL, -- cth: 'easyparcel', 'lalamove', 'whatsapp_api', 'webhooks'
  is_connected   BOOLEAN NOT NULL DEFAULT FALSE,
  environment    TEXT NOT NULL DEFAULT 'demo' CHECK (environment IN ('demo', 'live')),
  api_key        TEXT,
  config         JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_synced_at TIMESTAMPTZ,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_business_integrations_provider UNIQUE (business_id, provider)
);

CREATE INDEX IF NOT EXISTS idx_business_integrations_biz
  ON public.business_integrations (business_id, provider);

ALTER TABLE public.business_integrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Business integrations owner and staff read" ON public.business_integrations;
DROP POLICY IF EXISTS "Business integrations owner and staff write" ON public.business_integrations;

CREATE POLICY "Business integrations owner and staff read"
  ON public.business_integrations FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

DROP POLICY IF EXISTS "Business integrations owner and staff write" ON public.business_integrations;
CREATE POLICY "Business integrations owner and staff write"
  ON public.business_integrations FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = business_integrations.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(business_integrations.business_id, ARRAY['tenant_admin', 'manager'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 2. Jadual Penghantaran Pesanan (Rekod AWB, Kurier & Tracking EasyParcel)
CREATE TABLE IF NOT EXISTS public.order_shipments (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id            UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  order_id               UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  provider               TEXT NOT NULL DEFAULT 'easyparcel',
  environment            TEXT NOT NULL DEFAULT 'demo' CHECK (environment IN ('demo', 'live')),
  ep_order_no            TEXT,
  ep_parcel_no           TEXT,
  courier_id             TEXT,
  courier_name           TEXT,
  service_id             TEXT,
  service_name           TEXT,
  awb_number             TEXT,
  awb_pdf_url            TEXT,
  tracking_url           TEXT,
  shipping_cost          NUMERIC(10, 2) NOT NULL DEFAULT 0,
  weight_kg              NUMERIC(8, 2) NOT NULL DEFAULT 1.00,
  pickup_date            DATE,
  status                 TEXT NOT NULL DEFAULT 'created', -- created, paid, in_transit, delivered, failed, cancelled
  latest_tracking_status TEXT,
  tracking_events        JSONB NOT NULL DEFAULT '[]'::jsonb,
  sender_info            JSONB NOT NULL DEFAULT '{}'::jsonb,
  receiver_info          JSONB NOT NULL DEFAULT '{}'::jsonb,
  raw_response           JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_order_shipments_order_id
  ON public.order_shipments (order_id);
CREATE INDEX IF NOT EXISTS idx_order_shipments_business_id
  ON public.order_shipments (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_order_shipments_awb
  ON public.order_shipments (awb_number) WHERE awb_number IS NOT NULL;

ALTER TABLE public.order_shipments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Order shipments read policy" ON public.order_shipments;
DROP POLICY IF EXISTS "Order shipments write policy" ON public.order_shipments;

CREATE POLICY "Order shipments read policy"
  ON public.order_shipments FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_shipments.order_id
        AND (o.customer_id = auth.uid() OR o.owner_user_id = auth.uid())
    )
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

DROP POLICY IF EXISTS "Order shipments write policy" ON public.order_shipments;
CREATE POLICY "Order shipments write policy"
  ON public.order_shipments FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = order_shipments.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR public.is_active_staff_of(order_shipments.business_id, ARRAY['tenant_admin', 'manager', 'staff'])
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );

-- 3. Tambah lajur ringkas tracking pada jadual `orders` untuk paparan segera di aplikasi peniaga & pelanggan
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS courier_name TEXT,
  ADD COLUMN IF NOT EXISTS tracking_number TEXT,
  ADD COLUMN IF NOT EXISTS tracking_url TEXT,
  ADD COLUMN IF NOT EXISTS awb_pdf_url TEXT;

-- 4. Berikan kebenaran jadual kepada role `authenticated` & `service_role` (RLS kekal aktif melindungi setiap baris)
GRANT SELECT, INSERT, UPDATE, DELETE ON public.business_integrations TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.order_shipments TO authenticated;
GRANT ALL ON public.business_integrations TO service_role;
GRANT ALL ON public.order_shipments TO service_role;

-- <<< END: Ngam/supabase/migrations/20261126_easyparcel_integration.sql >>>


-- >>> START: Ngam/supabase/migrations/20261126_order_shipping_columns.sql <<<
-- ==============================================================================
-- ORDER: ADD SHIPPING_FEE AND SHIPPING_SERVICE_ID TO ORDERS
-- Tarikh : 2026-11-26
-- Fail   : 20261126_order_shipping_columns.sql
-- ==============================================================================
-- Asingkan kos penghantaran kurier daripada hasil jualan produk supaya laporan
-- jualan & payout peniaga lebih tepat, serta simpan service_id & courier_id untuk
-- fungsi 1-klik "Atur Penghantaran & Cetak AWB".

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS shipping_service_id TEXT,
  ADD COLUMN IF NOT EXISTS shipping_courier_id TEXT;

COMMENT ON COLUMN public.orders.shipping_fee IS 'Courier postage paid by customer (RM), separated from merchant product sales for payout calculation';
COMMENT ON COLUMN public.orders.shipping_service_id IS 'EasyParcel service_id chosen at customer checkout for 1-click AWB arrangement';
COMMENT ON COLUMN public.orders.shipping_courier_id IS 'EasyParcel courier_id chosen at customer checkout';

-- Reload PostgREST schema cache
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261126_order_shipping_columns.sql >>>


-- >>> START: Ngam/supabase/migrations/20261126_platform_integrations_oauth.sql <<<
-- ==============================================================================
-- BUSINESS: PLATFORM INTEGRATIONS OAUTH TOKEN STORE
-- Tarikh : 2026-11-26
-- Fail   : 20261126_platform_integrations_oauth.sql
-- ==============================================================================

-- Jadual selamat peringkat platform untuk menyimpan token OAuth 2.0
-- (cth: EasyParcel NextGen, Lalamove, dll.) — hanya boleh diakses oleh Service Role & Super Admin.
CREATE TABLE IF NOT EXISTS public.platform_integrations (
  provider           TEXT PRIMARY KEY, -- cth: 'easyparcel_nextgen'
  access_token       TEXT,
  refresh_token      TEXT,
  expires_at         TIMESTAMPTZ,
  refresh_expires_at TIMESTAMPTZ,
  redirect_uri       TEXT,
  metadata           JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.platform_integrations ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Platform integrations super admin only" ON public.platform_integrations;

CREATE POLICY "Platform integrations super admin only"
  ON public.platform_integrations FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
  );
-- <<< END: Ngam/supabase/migrations/20261126_platform_integrations_oauth.sql >>>


-- >>> START: Ngam/supabase/migrations/20261126_product_weight_for_shipping.sql <<<
-- ==============================================================================
-- INVENTORY: ADD PRODUCT WEIGHT_KG FOR SHIPPING & EASYPARCEL
-- Tarikh : 2026-11-26
-- Fail   : 20261126_product_weight_for_shipping.sql
-- ==============================================================================

-- Tambah lajur berat penghantaran (kg) pada jadual produk supaya kadar pos EasyParcel
-- dikira secara tepat mengikut berat sebenar item dalam troli pelanggan & pesanan peniaga.
ALTER TABLE public.business_products
  ADD COLUMN IF NOT EXISTS weight_kg NUMERIC(8, 2) NOT NULL DEFAULT 0.50 CHECK (weight_kg >= 0);
-- <<< END: Ngam/supabase/migrations/20261126_product_weight_for_shipping.sql >>>


-- >>> START: Ngam/supabase/migrations/20261128_feed_comments_rls_rpc_and_sync.sql <<<
-- ==============================================================================
-- HOTFIX: FEED COMMENTS TABLE SCHEMA, RLS POLICIES, ATOMIC LIKES RPC & COUNT SYNC
-- Tarikh : 2026-11-28
-- Fail   : 20261128_feed_comments_rls_rpc_and_sync.sql
-- ==============================================================================

-- 1. Pastikan jadual feed_comments & semua kolum penting wujud
CREATE TABLE IF NOT EXISTS public.feed_comments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_name TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  user_avatar TEXT DEFAULT '',
  comment_text TEXT NOT NULL DEFAULT '',
  likes_count INTEGER NOT NULL DEFAULT 0,
  liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.feed_comments
  ADD COLUMN IF NOT EXISTS user_name TEXT NOT NULL DEFAULT 'Pelanggan Ngam',
  ADD COLUMN IF NOT EXISTS user_avatar TEXT DEFAULT '',
  ADD COLUMN IF NOT EXISTS comment_text TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS likes_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now();

CREATE INDEX IF NOT EXISTS idx_feed_comments_post_created
  ON public.feed_comments (post_id, created_at ASC);

CREATE INDEX IF NOT EXISTS idx_feed_comments_user_id
  ON public.feed_comments (user_id);

-- 2. Aktifkan RLS dan tetapkan polisi bersih (baca awam, komen pengguna log masuk, padam penulis/pemilik kedai)
ALTER TABLE public.feed_comments ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "feed_comments_select_all" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_insert_auth" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_update_author" ON public.feed_comments;
DROP POLICY IF EXISTS "feed_comments_delete_author_or_owner" ON public.feed_comments;
DROP POLICY IF EXISTS "Anyone can read feed comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Authenticated users can insert feed comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Users can delete own comments" ON public.feed_comments;
DROP POLICY IF EXISTS "Enable read access for all users" ON public.feed_comments;
DROP POLICY IF EXISTS "Enable insert for authenticated users only" ON public.feed_comments;

DROP POLICY IF EXISTS "feed_comments_select_all" ON public.feed_comments;
CREATE POLICY "feed_comments_select_all"
  ON public.feed_comments
  FOR SELECT
  TO anon, authenticated
  USING (TRUE);

DROP POLICY IF EXISTS "feed_comments_insert_auth" ON public.feed_comments;
CREATE POLICY "feed_comments_insert_auth"
  ON public.feed_comments
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "feed_comments_update_author" ON public.feed_comments;
CREATE POLICY "feed_comments_update_author"
  ON public.feed_comments
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "feed_comments_delete_author_or_owner" ON public.feed_comments;
CREATE POLICY "feed_comments_delete_author_or_owner"
  ON public.feed_comments
  FOR DELETE
  TO authenticated
  USING (
    auth.uid() = user_id
    OR EXISTS (
      SELECT 1
      FROM public.feed_posts fp
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fp.id = feed_comments.post_id
        AND b.owner_user_id = auth.uid()
    )
  );

-- 3. RPC SECURITY DEFINER: Like/Unlike komen secara atomik (selamat RLS untuk semua pengguna)
CREATE OR REPLACE FUNCTION public.toggle_feed_comment_like(
  p_comment_id UUID,
  p_delta INTEGER,
  p_is_owner BOOLEAN DEFAULT FALSE
)
RETURNS TABLE(likes_count INTEGER, liked_by_owner BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_step INTEGER;
  v_actual_owner BOOLEAN := FALSE;
  v_new_likes INTEGER;
  v_new_owner_like BOOLEAN;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  -- Hadkan delta kepada -1 atau +1 sahaja untuk elak manipulasi
  v_step := CASE WHEN p_delta >= 0 THEN 1 ELSE -1 END;

  IF p_is_owner THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.feed_comments fc
      JOIN public.feed_posts fp ON fp.id = fc.post_id
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fc.id = p_comment_id
        AND b.owner_user_id = v_uid
    ) INTO v_actual_owner;
  END IF;

  UPDATE public.feed_comments fc
  SET
    likes_count = GREATEST(0, COALESCE(fc.likes_count, 0) + v_step),
    liked_by_owner = CASE
      WHEN v_actual_owner THEN (v_step > 0)
      ELSE COALESCE(fc.liked_by_owner, FALSE)
    END
  WHERE fc.id = p_comment_id
  RETURNING fc.likes_count, fc.liked_by_owner
  INTO v_new_likes, v_new_owner_like;

  RETURN QUERY SELECT COALESCE(v_new_likes, 0), COALESCE(v_new_owner_like, FALSE);
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;

-- 4. RPC SECURITY DEFINER: Padam komen bersama semua balasan (elak komen anak jadi orphan)
CREATE OR REPLACE FUNCTION public.delete_feed_comment_cascade(
  p_comment_id UUID
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_post_id UUID;
  v_author_id UUID;
  v_is_owner BOOLEAN := FALSE;
  v_deleted INTEGER := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT fc.post_id, fc.user_id
  INTO v_post_id, v_author_id
  FROM public.feed_comments fc
  WHERE fc.id = p_comment_id;

  IF v_post_id IS NULL THEN
    RETURN 0;
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.feed_posts fp
    JOIN public.businesses b ON b.id = fp.business_id
    WHERE fp.id = v_post_id
      AND b.owner_user_id = v_uid
  ) INTO v_is_owner;

  IF v_author_id IS DISTINCT FROM v_uid AND NOT v_is_owner THEN
    RAISE EXCEPTION 'Not authorized to delete this comment';
  END IF;

  -- Padam semua balasan (replies) bagi komen induk ini terlebih dahulu
  DELETE FROM public.feed_comments
  WHERE post_id = v_post_id
    AND comment_text LIKE ('[[REPLY:' || p_comment_id::TEXT || '|%');

  GET DIAGNOSTICS v_deleted = ROW_COUNT;

  -- Padam komen itu sendiri
  DELETE FROM public.feed_comments
  WHERE id = p_comment_id;

  RETURN v_deleted + 1;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_feed_comment_cascade(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.delete_feed_comment_cascade(UUID) TO authenticated;

-- 5. Trigger automatik untuk pastikan feed_posts.comments_count sentiasa 100% tepat
CREATE OR REPLACE FUNCTION public.sync_feed_post_comments_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID;
BEGIN
  v_post_id := COALESCE(NEW.post_id, OLD.post_id);
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET comments_count = (
      SELECT COUNT(*)::INTEGER
      FROM public.feed_comments
      WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_comments_count ON public.feed_comments;
CREATE TRIGGER trg_sync_feed_post_comments_count
  AFTER INSERT OR DELETE ON public.feed_comments
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_comments_count();

-- 6. Selaraskan semula semua comments_count sedia ada pada feed_posts
UPDATE public.feed_posts fp
SET comments_count = COALESCE((
  SELECT COUNT(*)::INTEGER
  FROM public.feed_comments fc
  WHERE fc.post_id = fp.id
), 0);
-- <<< END: Ngam/supabase/migrations/20261128_feed_comments_rls_rpc_and_sync.sql >>>


-- >>> START: Ngam/supabase/migrations/20261128_hotfix_audit_products_trigger_shop_id.sql <<<
-- ==============================================================================
-- HOTFIX: FIX AUDIT PRODUCTS TRIGGER SHOP_ID FIELD
-- Tarikh : 2026-11-28
-- Fail   : 20261128_hotfix_audit_products_trigger_shop_id.sql
-- ==============================================================================
-- Punca: `public.business_products` menggunakan kolum `shop_id` (bukan `business_id`),
-- menyebabkan ralat PostgreSQL 42703 (`record "new" has no field "business_id"`)
-- setiap kali harga produk diubah atau produk dipadam.
-- Penyelesaian: Guna `to_jsonb(NEW/OLD)` dengan fallback `business_id` -> `shop_id`
-- supaya trigger sentiasa selamat tanpa ralat kolum.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.trg_audit_products_critical_fn()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_business_id UUID;
  v_old_price TEXT;
  v_new_price TEXT;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_business_id := COALESCE(
      NULLIF(to_jsonb(OLD)->>'business_id', '')::UUID,
      NULLIF(to_jsonb(OLD)->>'shop_id', '')::UUID
    );

    IF v_business_id IS NOT NULL THEN
      PERFORM public._record_system_audit_log(
        v_business_id,
        'PRODUCT_DELETED',
        'critical',
        'product',
        OLD.id::TEXT,
        format('Item "%s" telah dipadam daripada katalog.', COALESCE(OLD.name, 'Item')),
        jsonb_build_object(
          'target_label', COALESCE(OLD.name, 'Item'),
          'details', jsonb_build_object(
            'name', COALESCE(OLD.name, 'Item'),
            'price', COALESCE(OLD.price, 0)
          )
        )
      );
    END IF;
    RETURN OLD;

  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.price IS DISTINCT FROM NEW.price THEN
      v_business_id := COALESCE(
        NULLIF(to_jsonb(NEW)->>'business_id', '')::UUID,
        NULLIF(to_jsonb(NEW)->>'shop_id', '')::UUID
      );

      IF v_business_id IS NOT NULL THEN
        v_old_price := 'RM ' || TO_CHAR(COALESCE(OLD.price, 0), 'FM999999990.00');
        v_new_price := 'RM ' || TO_CHAR(COALESCE(NEW.price, 0), 'FM999999990.00');
        PERFORM public._record_system_audit_log(
          v_business_id,
          'PRODUCT_PRICE_CHANGED',
          'warning',
          'product',
          NEW.id::TEXT,
          format('Harga "%s" diubah: Harga Jualan (%s → %s).', COALESCE(NEW.name, 'Item'), v_old_price, v_new_price),
          jsonb_build_object(
            'target_label', COALESCE(NEW.name, 'Item'),
            'changes', jsonb_build_array(
              jsonb_build_object(
                'field', 'price',
                'label', 'Harga Jualan',
                'from', v_old_price,
                'to', v_new_price
              )
            )
          )
        );
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_products_critical ON public.business_products;
CREATE TRIGGER trg_audit_products_critical
  AFTER UPDATE OR DELETE ON public.business_products
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_audit_products_critical_fn();
-- <<< END: Ngam/supabase/migrations/20261128_hotfix_audit_products_trigger_shop_id.sql >>>


-- >>> START: Ngam/supabase/migrations/20261129_feed_comments_table_grants.sql <<<
-- ==============================================================================
-- SECURITY PATCH: FEED COMMENTS TABLE GRANTS FOR ANON & AUTHENTICATED
-- Tarikh : 2026-11-29
-- Fail   : 20261129_feed_comments_table_grants.sql
-- ==============================================================================

-- Ralat 42501 "permission denied for table feed_comments" = role tiada GRANT asas
-- (RLS hanya berfungsi selepas GRANT wujud).
GRANT USAGE ON SCHEMA public TO anon, authenticated;

GRANT SELECT ON public.feed_comments TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_comments TO authenticated;

-- Polisi delete merujuk feed_posts & businesses; pastikan boleh dibaca
GRANT SELECT ON public.feed_posts TO anon, authenticated;
GRANT SELECT ON public.businesses TO anon, authenticated;

-- Pastikan fungsi RPC boleh dipanggil
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;
GRANT EXECUTE ON FUNCTION public.delete_feed_comment_cascade(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261129_feed_comments_table_grants.sql >>>


-- >>> START: Ngam/supabase/migrations/20261129_shared_pack_stock_and_manual_return_restock.sql <<<
-- ==============================================================================
-- INVENTORY: SHARED-POOL PACK STOCK & MANUAL RETURN RESTOCK
-- Tarikh : 2026-11-29
-- Fail   : 20261129_shared_pack_stock_and_manual_return_restock.sql
-- ==============================================================================
-- Purpose:
--   1. Adds `pack_qty` (stock multiplier, default 1) to `public.order_items`
--      so multi-pack / bundle variants (e.g. Set 1 = 1x, Set 2 = 2x, Set 3 = 3x)
--      draw atomically from a SINGLE shared parent product stock pool.
--   2. Adds `return_received_at` & `return_received_by` to `public.orders`.
--   3. Updates `deduct_order_stock` and `restore_order_stock` to multiply
--      `quantity * GREATEST(1, pack_qty)`.
--   4. Updates `fn_orders_auto_stock_sync` trigger so REFUNDED orders (and
--      orders cancelled AFTER shipping/completion) do NOT auto-restock.
--   5. Adds `confirm_return_and_restock(p_order_id UUID)` RPC so merchants
--      manually confirm physical return receipt before restoring stock.
-- ==============================================================================

-- 1. Pack multiplier on order_items
ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS pack_qty INTEGER NOT NULL DEFAULT 1;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'order_items_pack_qty_positive'
  ) THEN
    ALTER TABLE public.order_items
      ADD CONSTRAINT order_items_pack_qty_positive CHECK (pack_qty >= 1);
  END IF;
END $$;

-- 2. Return receipt tracking on orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS stock_deducted BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS stock_restored BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS return_received_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS return_received_by UUID NULL;

-- 3. Pack-aware atomic stock deduction RPC
CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_new_stock INTEGER;
  v_deducted_items INTEGER := 0;
  v_deducted_units INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, status, payment_status, stock_deducted
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  IF COALESCE(v_order.stock_deducted, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_deducted', true);
  END IF;

  IF LOWER(COALESCE(v_order.status, '')) IN ('cancelled', 'refunded') THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_cancelled_or_refunded');
  END IF;

  -- Aggregate base units (quantity * pack_qty) per parent product_id
  FOR v_item IN
    SELECT
      oi.product_id,
      SUM(GREATEST(0, COALESCE(oi.quantity, 0)) * GREATEST(1, COALESCE(oi.pack_qty, 1)))::INTEGER AS total_units
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_units <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      v_new_stock := GREATEST(0, COALESCE(v_cur_stock, 0) - v_item.total_units);
      UPDATE public.business_products
      SET stock = v_new_stock
      WHERE id = v_item.product_id;
      v_deducted_items := v_deducted_items + 1;
      v_deducted_units := v_deducted_units + v_item.total_units;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_deducted = TRUE,
      stock_restored = FALSE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'deducted_products', v_deducted_items,
    'deducted_units', v_deducted_units
  );
END;
$$;

-- 4. Pack-aware atomic stock restoration RPC
CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_item RECORD;
  v_cur_stock INTEGER;
  v_restored_items INTEGER := 0;
  v_restored_units INTEGER := 0;
BEGIN
  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, stock_deducted, stock_restored
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  IF COALESCE(v_order.stock_deducted, FALSE) = FALSE THEN
    RETURN jsonb_build_object('ok', true, 'skipped', 'never_deducted');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  FOR v_item IN
    SELECT
      oi.product_id,
      SUM(GREATEST(0, COALESCE(oi.quantity, 0)) * GREATEST(1, COALESCE(oi.pack_qty, 1)))::INTEGER AS total_units
    FROM public.order_items oi
    WHERE oi.order_id = p_order_id
      AND oi.product_id IS NOT NULL
    GROUP BY oi.product_id
    ORDER BY oi.product_id
  LOOP
    IF v_item.total_units <= 0 THEN
      CONTINUE;
    END IF;

    SELECT bp.stock
    INTO v_cur_stock
    FROM public.business_products bp
    WHERE bp.id = v_item.product_id
      AND LOWER(COALESCE(bp.item_type, 'product')) <> 'service'
      AND COALESCE(bp.track_inventory, TRUE) = TRUE
    FOR UPDATE;

    IF FOUND THEN
      UPDATE public.business_products
      SET stock = GREATEST(0, COALESCE(v_cur_stock, 0) + v_item.total_units)
      WHERE id = v_item.product_id;
      v_restored_items := v_restored_items + 1;
      v_restored_units := v_restored_units + v_item.total_units;
    END IF;
  END LOOP;

  UPDATE public.orders
  SET stock_restored = TRUE
  WHERE id = p_order_id;

  RETURN jsonb_build_object(
    'ok', true,
    'restored_products', v_restored_items,
    'restored_units', v_restored_units
  );
END;
$$;

-- 5. Merchant-verified manual return receipt & restock RPC
CREATE OR REPLACE FUNCTION public.confirm_return_and_restock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_order RECORD;
  v_is_authorized BOOLEAN := FALSE;
  v_res JSONB;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'unauthenticated');
  END IF;

  IF p_order_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'null_order_id');
  END IF;

  SELECT id, business_id, owner_user_id, status, payment_status, stock_deducted, stock_restored
  INTO v_order
  FROM public.orders
  WHERE id = p_order_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_found');
  END IF;

  -- Verify merchant owner or active staff permission
  IF v_order.owner_user_id = v_uid THEN
    v_is_authorized := TRUE;
  ELSIF v_order.business_id IS NOT NULL THEN
    SELECT EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = v_order.business_id AND b.owner_id = v_uid
    ) OR EXISTS (
      SELECT 1 FROM public.business_staff bs
      WHERE bs.business_id = v_order.business_id
        AND bs.user_id = v_uid
        AND LOWER(COALESCE(bs.status, 'active')) = 'active'
    ) INTO v_is_authorized;
  END IF;

  IF NOT v_is_authorized THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;

  IF LOWER(COALESCE(v_order.status, '')) NOT IN ('refunded', 'cancelled')
     AND LOWER(COALESCE(v_order.payment_status, '')) <> 'refunded' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'order_not_refunded_or_cancelled');
  END IF;

  IF COALESCE(v_order.stock_restored, FALSE) = TRUE THEN
    RETURN jsonb_build_object('ok', true, 'already_restored', true);
  END IF;

  v_res := public.restore_order_stock(p_order_id);

  UPDATE public.orders
  SET return_received_at = NOW(),
      return_received_by = v_uid
  WHERE id = p_order_id;

  RETURN v_res || jsonb_build_object('return_received_at', NOW());
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.confirm_return_and_restock(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.confirm_return_and_restock(UUID) TO authenticated, service_role;

-- 6. Update auto-stock trigger:
--    - Paid -> auto-deduct (pack-aware)
--    - Cancelled BEFORE leaving store (pending/preparing/ready & not refunded) -> auto-restore
--    - Refunded OR cancelled after shipped/completed -> DO NOT auto-restore (merchant must confirm receipt)
CREATE OR REPLACE FUNCTION public.fn_orders_auto_stock_sync()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Auto-deduct when order transitions to paid
  IF LOWER(COALESCE(NEW.payment_status, '')) = 'paid'
     AND LOWER(COALESCE(NEW.status, '')) NOT IN ('cancelled', 'refunded')
     AND COALESCE(NEW.stock_deducted, FALSE) = FALSE THEN
    PERFORM public.deduct_order_stock(NEW.id);
  END IF;

  -- Only auto-restore on pre-shipment cancellation (never on refund or post-shipment cancel)
  IF LOWER(COALESCE(NEW.status, '')) = 'cancelled'
     AND LOWER(COALESCE(OLD.status, '')) IN ('pending', 'preparing', 'ready')
     AND LOWER(COALESCE(NEW.payment_status, '')) <> 'refunded'
     AND COALESCE(NEW.stock_deducted, FALSE) = TRUE
     AND COALESCE(NEW.stock_restored, FALSE) = FALSE THEN
    PERFORM public.restore_order_stock(NEW.id);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_auto_stock_sync ON public.orders;
CREATE TRIGGER trg_orders_auto_stock_sync
  AFTER UPDATE OF status, payment_status ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.fn_orders_auto_stock_sync();
-- <<< END: Ngam/supabase/migrations/20261129_shared_pack_stock_and_manual_return_restock.sql >>>


-- >>> START: Ngam/supabase/migrations/20261130_fix_chip_variant_price_and_shipping_fee.sql <<<
-- ==============================================================================
-- PAYMENT: FIX VARIANT PRICE & SHIPPING FEE IN CHIP SERVER CALCULATION
-- Tarikh : 2026-11-30
-- Fail   : 20261130_fix_chip_variant_price_and_shipping_fee.sql
-- ==============================================================================
-- Membaiki dua pepijat kritikal dalam `calculate_and_lock_order_for_chip`:
--  1. Sebelum ini fungsi hanya menggunakan `COALESCE(bp.price, oi.unit_price)` yang
--     menimpa harga varian/saiz produk (cth. 2kg = RM72.00) dengan harga asas
--     `business_products.price` (cth. RM22.50).
--     Kini fungsi menyemak array JSONB `business_products.variants` secara selamat
--     (padanan nama varian & harga) dan hanya mengenakan lantai harga minimum
--     supaya harga varian & add-on/modifier sentiasa tepat dan tidak boleh dimanipulasi.
--  2. Sebelum ini `orders.shipping_fee` (kos pos kurier EasyParcel) tidak ditambah
--     ke dalam `total_cents` & `orders.total`, lalu hilang semasa pembayaran CHIP.
--     Kini `shipping_fee` ditambah ke jumlah pelanggan (`total_cents`), manakala
--     komisen platform kekal dikira atas jualan produk sahaja (bukan kos pos).
-- ==============================================================================
-- [bootstrap] stripped top-level BEGIN;
-- Pastikan lajur shipping_fee wujud pada jadual orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00;

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);

DROP FUNCTION IF EXISTS public.calculate_and_lock_order_for_chip(TEXT, TEXT);
CREATE OR REPLACE FUNCTION public.calculate_and_lock_order_for_chip(
  p_order_id TEXT,
  p_payment_channel TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_booking public.bookings%ROWTYPE;
  v_business RECORD;
  v_is_uuid BOOLEAN := false;
  v_is_order BOOLEAN := false;
  v_is_booking BOOLEAN := false;
  v_order_uuid UUID;
  v_calc_subtotal_cents BIGINT := 0;
  v_discount_cents BIGINT := 0;
  v_discounted_subtotal_cents BIGINT := 0;
  v_shipping_fee_cents BIGINT := 0;
  v_notes_pos_match TEXT[];
  v_gateway_fee_cents BIGINT := 0;
  v_commission_rate NUMERIC(5, 2) := 5.00;
  v_commission_cents BIGINT := 0;
  v_customer_total_cents BIGINT := 0;
  v_merchant_net_cents BIGINT := 0;

  -- Pemboleh ubah gelung pengiraan item & varian
  v_item RECORD;
  v_item_qty BIGINT;
  v_item_unit_price NUMERIC;
  v_bp_price NUMERIC;
  v_variants JSONB;
  v_var JSONB;
  v_var_name TEXT;
  v_var_opt1 TEXT;
  v_var_opt2 TEXT;
  v_var_price NUMERIC;
  v_item_name_lower TEXT;
  v_matched_var_price NUMERIC;
  v_matched_var_len INTEGER;
  v_floor_price NUMERIC;
  v_auth_unit_price NUMERIC;
BEGIN
  IF p_order_id IS NULL OR TRIM(p_order_id) = '' THEN
    RAISE EXCEPTION 'Order/Booking reference is required.';
  END IF;

  -- Semak sama ada p_order_id ialah UUID yang sah
  BEGIN
    v_order_uuid := TRIM(p_order_id)::uuid;
    v_is_uuid := true;
  EXCEPTION WHEN OTHERS THEN
    v_is_uuid := false;
  END;

  -- KES A: Rujukan tempahan ('RZRV-' / 'NB...') atau sepadan dalam jadual `bookings`
  IF p_order_id LIKE 'RZRV-%' OR p_order_id ~ '^NB[0-9]{6}[A-Z0-9]{6}$' THEN
    SELECT * INTO v_booking
    FROM public.bookings
    WHERE booking_metadata->>'booking_id' = p_order_id
       OR booking_metadata->>'short_ref' = p_order_id
    FOR UPDATE;
    IF FOUND THEN
      v_is_booking := true;
    END IF;
  ELSIF v_is_uuid THEN
    -- Kunci rekod dalam `orders` dahulu
    SELECT * INTO v_order
    FROM public.orders
    WHERE id = v_order_uuid
    FOR UPDATE;
    IF FOUND THEN
      v_is_order := true;
    ELSE
      -- Jika tiada dalam `orders`, semak dalam `bookings` mengikut UUID
      SELECT * INTO v_booking
      FROM public.bookings
      WHERE id = v_order_uuid
      FOR UPDATE;
      IF FOUND THEN
        v_is_booking := true;
      END IF;
    END IF;
  END IF;

  -- ===========================================================================
  -- CABANG 1: TEMPAHAN (BOOKING)
  -- ===========================================================================
  IF v_is_booking THEN
    IF COALESCE(v_booking.booking_metadata->>'payment_status', '') = 'paid' THEN
      RAISE EXCEPTION 'Tempahan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_booking.business_id;

    v_calc_subtotal_cents := ROUND(COALESCE(v_booking.total_price, 0) * 100)::bigint;
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents);

    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_discounted_subtotal_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_discounted_subtotal_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_discounted_subtotal_cents * 0.010)::bigint);
    END IF;

    v_customer_total_cents := v_discounted_subtotal_cents;
    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    RETURN jsonb_build_object(
      'target_type', 'booking',
      'order_id', p_order_id,
      'booking_uuid', v_booking.id,
      'business_id', v_booking.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', 0,
      'shipping_fee_cents', 0,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );

  -- ===========================================================================
  -- CABANG 2: PESANAN PRODUK / F&B (ORDER)
  -- ===========================================================================
  ELSIF v_is_order THEN
    IF v_order.payment_status = 'paid' THEN
      RAISE EXCEPTION 'Pesanan ini telah pun dibayar.';
    END IF;

    SELECT id, business_name, COALESCE(platform_fee_percent, 5.0) AS fee_pct
    INTO v_business
    FROM public.businesses
    WHERE id = v_order.business_id;

    -- 1. Kira semula subjumlah item secara tepat termasuk harga VARIAN & MODIFIER
    v_calc_subtotal_cents := 0;

    FOR v_item IN
      SELECT
        oi.product_id,
        oi.product_name,
        oi.quantity,
        oi.unit_price,
        oi.subtotal,
        bp.id AS bp_id,
        bp.price AS bp_price,
        CASE
          WHEN bp.id IS NOT NULL THEN to_jsonb(bp)->'variants'
          ELSE NULL
        END AS bp_variants
      FROM public.order_items oi
      LEFT JOIN public.business_products bp ON bp.id = oi.product_id
      WHERE oi.order_id = v_order.id
    LOOP
      v_item_qty := GREATEST(COALESCE(v_item.quantity, 1), 1);
      v_item_unit_price := COALESCE(v_item.unit_price, 0);
      IF v_item_unit_price <= 0 AND COALESCE(v_item.subtotal, 0) > 0 THEN
        v_item_unit_price := v_item.subtotal / v_item_qty;
      END IF;

      IF v_item.bp_id IS NOT NULL THEN
        v_bp_price := GREATEST(COALESCE(v_item.bp_price, 0), 0);
        v_variants := v_item.bp_variants;
        v_matched_var_price := 0;
        v_matched_var_len := 0;
        v_item_name_lower := LOWER(COALESCE(v_item.product_name, ''));

        IF v_variants IS NOT NULL
           AND jsonb_typeof(v_variants) = 'array'
           AND jsonb_array_length(v_variants) > 0 THEN

          -- A. Cuba padankan nama varian dalam `oi.product_name` (cth. "Royal Canin INDOOR 27 (2kg)")
          FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
          LOOP
            v_var_name := LOWER(TRIM(COALESCE(v_var->>'name', '')));
            v_var_opt1 := LOWER(TRIM(COALESCE(v_var->>'option1', '')));
            v_var_opt2 := LOWER(TRIM(COALESCE(v_var->>'option2', '')));
            BEGIN
              v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
            EXCEPTION WHEN OTHERS THEN
              v_var_price := NULL;
            END;

            IF v_var_price IS NOT NULL AND v_var_price > 0 THEN
              IF v_var_name <> '' AND (
                   POSITION('(' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ' •' IN v_item_name_lower) > 0
                OR POSITION('• ' || v_var_name || ')' IN v_item_name_lower) > 0
                OR POSITION('(' || v_var_name || ',' IN v_item_name_lower) > 0
                OR POSITION(v_var_name IN v_item_name_lower) > 0
              ) THEN
                IF LENGTH(v_var_name) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_name);
                END IF;
              ELSIF v_var_opt1 <> '' AND v_var_opt2 <> ''
                AND POSITION(v_var_opt1 IN v_item_name_lower) > 0
                AND POSITION(v_var_opt2 IN v_item_name_lower) > 0 THEN
                IF (LENGTH(v_var_opt1) + LENGTH(v_var_opt2)) >= v_matched_var_len THEN
                  v_matched_var_price := v_var_price;
                  v_matched_var_len := LENGTH(v_var_opt1) + LENGTH(v_var_opt2);
                END IF;
              END IF;
            END IF;
          END LOOP;

          -- B. Jika tiada padanan nama, cuba padanan harga tepat dengan mana-mana varian sah
          IF v_matched_var_price <= 0 AND v_item_unit_price > 0 THEN
            FOR v_var IN SELECT value FROM jsonb_array_elements(v_variants)
            LOOP
              BEGIN
                v_var_price := NULLIF(TRIM(COALESCE(v_var->>'price', '')), '')::numeric;
              EXCEPTION WHEN OTHERS THEN
                v_var_price := NULL;
              END;
              IF v_var_price IS NOT NULL
                 AND v_var_price > 0
                 AND ABS(v_var_price - v_item_unit_price) < 0.02 THEN
                v_matched_var_price := v_var_price;
                EXIT;
              END IF;
            END LOOP;
          END IF;
        END IF;

        -- Lantai harga sah: harga varian dipadankan (jika ada), selain itu harga asas produk.
        -- GREATEST membenarkan harga add-on/modifier sah tetapi menyekat cubaan menurunkan harga.
        v_floor_price := CASE
          WHEN v_matched_var_price > 0 THEN v_matched_var_price
          ELSE v_bp_price
        END;
        v_auth_unit_price := GREATEST(v_floor_price, v_item_unit_price);
      ELSE
        -- Item tersuai tanpa product_id
        v_auth_unit_price := GREATEST(0, v_item_unit_price);
      END IF;

      v_calc_subtotal_cents := v_calc_subtotal_cents
        + (ROUND(v_auth_unit_price * 100)::bigint * v_item_qty);
    END LOOP;

    -- Sandaran jika tiada baris `order_items`
    IF v_calc_subtotal_cents <= 0 THEN
      v_calc_subtotal_cents := ROUND(COALESCE(v_order.total, 0) * 100)::bigint;
    END IF;

    -- 2. Kos penghantaran kurier (`orders.shipping_fee`, atau sandaran dari tag nota `[Kurier: ... | Pos: RMx.xx]`)
    v_shipping_fee_cents := GREATEST(0, ROUND(COALESCE(v_order.shipping_fee, 0) * 100)::bigint);
    IF v_shipping_fee_cents <= 0 AND COALESCE(v_order.notes, '') <> '' THEN
      v_notes_pos_match := regexp_match(v_order.notes, 'Pos:\s*RM\s*([0-9]+(?:\.[0-9]{1,2})?)', 'i');
      IF v_notes_pos_match IS NOT NULL AND v_notes_pos_match[1] IS NOT NULL THEN
        BEGIN
          v_shipping_fee_cents := GREATEST(0, ROUND((v_notes_pos_match[1]::numeric) * 100)::bigint);
        EXCEPTION WHEN OTHERS THEN
          v_shipping_fee_cents := 0;
        END;
      END IF;
    END IF;

    -- 3. Diskaun baucar (terhad kepada subjumlah produk, bukan kos pos)
    v_discount_cents := LEAST(GREATEST(COALESCE(v_order.discount_cents, 0), 0), v_calc_subtotal_cents);
    v_discounted_subtotal_cents := GREATEST(0, v_calc_subtotal_cents - v_discount_cents);

    -- 4. Jumlah sebenar pelanggan = (Subjumlah Produk - Diskaun) + Kos Penghantaran
    v_customer_total_cents := v_discounted_subtotal_cents + v_shipping_fee_cents;

    -- 5. Komisen Platform dikira atas jualan produk bersih (bawah RM 10.00 = 0%)
    IF v_discounted_subtotal_cents < 1000 THEN
      v_commission_cents := 0;
    ELSE
      v_commission_rate := COALESCE(v_business.fee_pct, 5.00);
      v_commission_cents := ROUND((v_discounted_subtotal_cents * v_commission_rate) / 100.0)::bigint;
    END IF;

    -- 6. Caj Gerbang Pembayaran dikira atas jumlah sebenar yang dibayar melalui CHIP
    IF LOWER(p_payment_channel) = 'fpx' THEN
      v_gateway_fee_cents := GREATEST(100, ROUND(v_customer_total_cents * 0.015)::bigint);
    ELSIF LOWER(p_payment_channel) = 'card' THEN
      v_gateway_fee_cents := ROUND(v_customer_total_cents * 0.024)::bigint;
    ELSE
      v_gateway_fee_cents := GREATEST(20, ROUND(v_customer_total_cents * 0.010)::bigint);
    END IF;

    v_merchant_net_cents := GREATEST(0, v_customer_total_cents - v_commission_cents - v_gateway_fee_cents);

    -- 7. Simpan nilai berwibawa kembali ke `public.orders`
    UPDATE public.orders
    SET subtotal_cents = v_calc_subtotal_cents,
        discount_cents = v_discount_cents,
        shipping_fee = ROUND((v_shipping_fee_cents / 100.0)::numeric, 2),
        gateway_fee_cents = v_gateway_fee_cents,
        platform_commission_cents = v_commission_cents,
        merchant_net_cents = v_merchant_net_cents,
        total_cents = v_customer_total_cents,
        total = ROUND((v_customer_total_cents / 100.0)::numeric, 2),
        updated_at = NOW()
    WHERE id = v_order.id;

    RETURN jsonb_build_object(
      'target_type', 'order',
      'order_id', v_order.id,
      'business_id', v_order.business_id,
      'business_name', v_business.business_name,
      'subtotal_cents', v_calc_subtotal_cents,
      'discount_cents', v_discount_cents,
      'shipping_fee_cents', v_shipping_fee_cents,
      'gateway_fee_cents', v_gateway_fee_cents,
      'platform_commission_cents', v_commission_cents,
      'merchant_net_cents', v_merchant_net_cents,
      'total_cents', v_customer_total_cents,
      'total_rm', ROUND((v_customer_total_cents / 100.0)::numeric, 2)
    );
  ELSE
    RAISE EXCEPTION 'Pesanan atau tempahan tidak ditemui untuk rujukan: %', p_order_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_and_lock_order_for_chip(TEXT, TEXT) TO service_role;
-- [bootstrap] stripped top-level COMMIT;
NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261130_fix_chip_variant_price_and_shipping_fee.sql >>>


-- >>> START: Ngam/supabase/migrations/20261201_booking_overlap_server_guard.sql <<<
-- ==============================================================================
-- BOOKING: SERVER-SIDE OVERLAP GUARD (SAME SLOT + SAME STAFF) & DURATION IN SLOT RPC
-- Tarikh : 2026-12-01
-- Fail   : 20261201_booking_overlap_server_guard.sql
-- ==============================================================================
-- MASALAH:
--  1. Semakan slot hanya dibuat di app (client). Dua tempahan berasingan boleh
--     lepas untuk masa + staf yang sama (race / app lama / tempahan duration panjang).
--  2. RPC `get_booked_slots` tidak memulangkan `estimated_duration_mins`,
--     jadi tempahan 3 jam hanya dikira menghalang 1 jam oleh pelanggan lain.
-- PENYELESAIAN:
--  A. RPC kini memulangkan duration / nights / check-out (masih tanpa nama/telefon).
--  B. Trigger `trg_prevent_booking_overlap` menolak (ERRCODE 23505) tempahan pelanggan
--     yang bertindih masa dengan tempahan aktif lain bagi staf yang sama.
--     Perniagaan tanpa staf berdaftar (1 sumber) turut dilindungi.
--     Tempahan penginapan (overnight) & tempahan merchant/walk-in tidak disekat.
-- ==============================================================================

-- A. RPC with duration info -----------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- B. Overlap guard trigger ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.booking_start_minutes(p_time text)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_time ~ '^\s*\d{1,2}:\d{2}'
    THEN (substring(p_time from '^\s*(\d{1,2}):')::int * 60)
       + substring(p_time from '^\s*\d{1,2}:(\d{2})')::int
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.booking_duration_minutes(p_meta jsonb)
RETURNS integer
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT GREATEST(
    60,
    COALESCE(
      NULLIF(p_meta->>'estimated_duration_mins', '')::numeric,
      NULLIF(p_meta->>'duration_hours', '')::numeric * 60,
      60
    )::int
  );
$$;

CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_staff     uuid;
  v_start     integer;
  v_end       integer;
  v_conflicts integer;
  v_has_staff boolean;
BEGIN
  -- Only guard active bookings.
  IF NEW.status NOT IN ('holding', 'pending', 'confirmed', 'in_progress') THEN
    RETURN NEW;
  END IF;

  -- Skip: service role / merchant-created (walk-ins, manual) bookings.
  IF v_uid IS NULL THEN RETURN NEW; END IF;
  IF NOT (
    NEW.customer_id = v_uid
    OR (NEW.booking_metadata->>'customer_auth_id') = v_uid::text
  ) THEN
    RETURN NEW;
  END IF;

  -- Skip: overnight stays (date-range based, handled by the app).
  IF NEW.booking_metadata ? 'nights_count' OR NEW.booking_metadata ? 'check_out_date' THEN
    RETURN NEW;
  END IF;

  v_start := public.booking_start_minutes(NEW.booking_time);
  IF v_start IS NULL THEN RETURN NEW; END IF;
  v_end := v_start + public.booking_duration_minutes(NEW.booking_metadata);

  v_staff := COALESCE(
    NEW.staff_id,
    NULLIF(NEW.booking_metadata->>'staff_id', '')::uuid
  );

  IF v_staff IS NULL THEN
    -- "Any staff": only enforce when the business has no registered staff (single resource).
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = NEW.business_id AND tm.status = 'active'
    ) INTO v_has_staff;
    IF v_has_staff THEN RETURN NEW; END IF;
  END IF;

  SELECT count(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND b.id <> NEW.id
    AND b.status IN ('holding', 'pending', 'confirmed', 'in_progress')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes')
    AND NOT (b.booking_metadata ? 'nights_count')
    AND (
      v_staff IS NULL
      OR COALESCE(b.staff_id, NULLIF(b.booking_metadata->>'staff_id', '')::uuid) = v_staff
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_booking_overlap ON public.bookings;
CREATE TRIGGER trg_prevent_booking_overlap
  BEFORE INSERT OR UPDATE OF status, booking_date, booking_time, staff_id, booking_metadata
  ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_booking_overlap();
-- <<< END: Ngam/supabase/migrations/20261201_booking_overlap_server_guard.sql >>>


-- >>> START: Ngam/supabase/migrations/20261201_feed_music_library.sql <<<
-- ==============================================================================
-- FEED & MUSIC: CREATE FEED MUSIC LIBRARY, SAVED SOUNDS & POST MUSIC COLUMNS
-- Tarikh : 2026-12-01
-- Fail   : 20261201_feed_music_library.sql
-- ==============================================================================
-- Membina jadual pustaka muzik bebas royalti untuk Ngam Feed:
--  1. `public.feed_music_tracks` — katalog lagu latar (MP3/M4A di Cloudflare R2)
--     yang diuruskan oleh admin dan boleh dipilih oleh peniaga/pengguna.
--  2. `public.saved_feed_music`  — senarai muzik/bunyi asal yang disimpan pengguna.
--  3. Lajur muzik pilihan pada `public.feed_posts` supaya setiap post boleh
--     memautkan lagu pustaka atau bunyi asal.
-- ==============================================================================

-- 1. Feed Music Tracks (Royalty-free / R2 catalog)
CREATE TABLE IF NOT EXISTS public.feed_music_tracks (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title            TEXT NOT NULL,
  artist           TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url        TEXT NOT NULL,
  cover_url        TEXT,
  duration_seconds INTEGER NOT NULL DEFAULT 30,
  mood             TEXT NOT NULL DEFAULT 'trending',
  is_active        BOOLEAN NOT NULL DEFAULT true,
  use_count        INTEGER NOT NULL DEFAULT 0,
  created_by       UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_music_tracks_active_uses
  ON public.feed_music_tracks (is_active, use_count DESC, created_at DESC);

ALTER TABLE public.feed_music_tracks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can view active feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Public can view active feed music tracks"
  ON public.feed_music_tracks FOR SELECT
  USING (is_active = true OR auth.role() = 'authenticated');

DROP POLICY IF EXISTS "Admins can manage feed music tracks" ON public.feed_music_tracks;
CREATE POLICY "Admins can manage feed music tracks"
  ON public.feed_music_tracks FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

-- 2. Saved Feed Music (per-user bookmarks for library tracks & original sounds)
CREATE TABLE IF NOT EXISTS public.saved_feed_music (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  track_id    TEXT NOT NULL,
  track_title TEXT NOT NULL,
  track_artist TEXT NOT NULL DEFAULT 'Ngam Audio',
  audio_url   TEXT,
  cover_url   TEXT,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  UNIQUE (user_id, track_id)
);

CREATE INDEX IF NOT EXISTS idx_saved_feed_music_user
  ON public.saved_feed_music (user_id, created_at DESC);

ALTER TABLE public.saved_feed_music ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own saved feed music" ON public.saved_feed_music;
CREATE POLICY "Users manage own saved feed music"
  ON public.saved_feed_music FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Optional music metadata columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_track_id UUID REFERENCES public.feed_music_tracks(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS music_title    TEXT,
  ADD COLUMN IF NOT EXISTS music_artist   TEXT,
  ADD COLUMN IF NOT EXISTS music_audio_url TEXT;

CREATE INDEX IF NOT EXISTS idx_feed_posts_music_track_id
  ON public.feed_posts (music_track_id)
  WHERE music_track_id IS NOT NULL;

-- 4. Table privileges for anon & authenticated (RLS enforces row-level access)
GRANT SELECT ON public.feed_music_tracks TO anon, authenticated;
GRANT INSERT, UPDATE, DELETE ON public.feed_music_tracks TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.saved_feed_music TO authenticated;
-- <<< END: Ngam/supabase/migrations/20261201_feed_music_library.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_expire_unpaid_booking_holds.sql <<<
-- ==============================================================================
-- BOOKING: AUTO-EXPIRE UNPAID PREPAID BOOKING HOLDS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_expire_unpaid_booking_holds.sql
-- ==============================================================================
-- Tujuan:
--   1. Menyediakan RPC SECURITY DEFINER `public.expire_unpaid_booking_holds(p_hold_minutes)`
--      untuk menukar tempahan prabayar (`status = 'holding'` yang mempunyai `short_ref`)
--      yang telah melebihi tempoh bayaran (lalai: 10 minit) kepada `status = 'cancelled'`
--      supaya rekod dipindahkan kemas ke Sejarah pelanggan dan slot dilepaskan.
--   2. Memadam kunci sementara Step 1 (tanpa `short_ref`) yang terbiar melebihi tempoh.
--   3. Menjadualkan tugasan `pg_cron` setiap 5 minit secara automatik (jika tersedia).
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.expire_unpaid_booking_holds(
  p_hold_minutes INTEGER DEFAULT 10
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_hold_mins INTEGER := GREATEST(5, COALESCE(p_hold_minutes, 10));
  v_cancelled_count INTEGER := 0;
  v_deleted_drafts INTEGER := 0;
BEGIN
  -- 1. Cancel expired prepaid bookings (those that reached payment & have a short_ref/booking_id)
  UPDATE public.bookings
  SET status = 'cancelled',
      booking_metadata = COALESCE(booking_metadata, '{}'::jsonb) || jsonb_build_object(
        'cancellation_reason', 'Tamat Tempoh Pembayaran (Auto-Expired)',
        'cancelled_at', NOW()
      )
  WHERE status = 'holding'
    AND LOWER(COALESCE(booking_metadata->>'payment_status', 'pending')) <> 'paid'
    AND (
      NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NOT NULL
      OR NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NOT NULL
    )
    AND (
      (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NOT NULL
        AND (booking_metadata->>'payment_expires_at')::timestamptz < NOW()
      )
      OR (
        NULLIF(TRIM(COALESCE(booking_metadata->>'payment_expires_at', '')), '') IS NULL
        AND created_at < (NOW() - make_interval(mins => v_hold_mins))
      )
    );
  GET DIAGNOSTICS v_cancelled_count = ROW_COUNT;

  -- 2. Clean up abandoned Step 1 browsing holds (never reached payment, no short_ref)
  DELETE FROM public.bookings
  WHERE status = 'holding'
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'short_ref', '')), '') IS NULL
    AND NULLIF(TRIM(COALESCE(booking_metadata->>'booking_id', '')), '') IS NULL
    AND created_at < (NOW() - make_interval(mins => v_hold_mins));
  GET DIAGNOSTICS v_deleted_drafts = ROW_COUNT;

  RETURN jsonb_build_object(
    'ok', true,
    'hold_minutes', v_hold_mins,
    'expired_prepaid_bookings', v_cancelled_count,
    'cleaned_browsing_holds', v_deleted_drafts
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_booking_holds(INTEGER) TO authenticated, service_role;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('ngam_expire_unpaid_booking_holds')
    WHERE EXISTS (
      SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_booking_holds'
    );

    PERFORM cron.schedule(
      'ngam_expire_unpaid_booking_holds',
      '*/5 * * * *',
      'SELECT public.expire_unpaid_booking_holds(10);'
    );
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    NULL;
END $$;
-- <<< END: Ngam/supabase/migrations/20261202_expire_unpaid_booking_holds.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_feed_interactions_per_user.sql <<<
-- ==============================================================================
-- FEED & MUSIC: PER-USER DEDUPLICATED LIKES, SAVES & SHARES FOR FEED POSTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_interactions_per_user.sql
-- ==============================================================================
-- Membaiki pepijat kiraan Like, Simpan & Kongsi yang berganda apabila akaun sama
-- dibuka di peranti berbeza (telefon + laptop):
--  1. Tambah lajur `saves_count` pada `public.feed_posts`.
--  2. Bina jadual `feed_post_likes` & `feed_post_saves` dengan kekangan
--     PRIMARY KEY (post_id, user_id) supaya 1 akaun = maksimum 1 like & 1 simpan
--     merentas semua peranti.
--  3. Kemas kini RPC `toggle_feed_post_like`, tambah `toggle_feed_post_save` dan
--     `increment_feed_post_shares` untuk simpan & segerak kiraan tepat di server.
-- ==============================================================================

-- 1. Pastikan lajur saves_count & shares_count wujud pada feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS saves_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shares_count INTEGER NOT NULL DEFAULT 0;

-- 2. Jadual per-user likes
CREATE TABLE IF NOT EXISTS public.feed_post_likes (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_likes_user ON public.feed_post_likes (user_id);

ALTER TABLE public.feed_post_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post likes" ON public.feed_post_likes;
CREATE POLICY "Users manage own feed post likes"
  ON public.feed_post_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 3. Jadual per-user saves
CREATE TABLE IF NOT EXISTS public.feed_post_saves (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_saves_user ON public.feed_post_saves (user_id);

ALTER TABLE public.feed_post_saves ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post saves" ON public.feed_post_saves;
CREATE POLICY "Users manage own feed post saves"
  ON public.feed_post_saves FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_post_likes TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_saves TO authenticated;

-- 4. RPC: Deduplicated per-user Like toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_like(uuid, boolean);
DROP FUNCTION IF EXISTS public.toggle_feed_post_like(UUID, BOOLEAN);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_like(
  p_post_id   UUID,
  p_increment BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_increment THEN
      INSERT INTO public.feed_post_likes (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_likes
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_likes
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET likes_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET likes_count = GREATEST(0, COALESCE(likes_count, 0) + CASE WHEN p_increment THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING likes_count INTO v_count;

    RETURN jsonb_build_object('liked', p_increment, 'likes_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_like(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_like(uuid, boolean) TO anon, authenticated;

-- 5. RPC: Deduplicated per-user Save toggle
DROP FUNCTION IF EXISTS public.toggle_feed_post_save(uuid, boolean);
CREATE OR REPLACE FUNCTION public.toggle_feed_post_save(
  p_post_id UUID,
  p_save    BOOLEAN
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    IF p_save THEN
      INSERT INTO public.feed_post_saves (post_id, user_id)
      VALUES (p_post_id, v_uid)
      ON CONFLICT (post_id, user_id) DO NOTHING;
    ELSE
      DELETE FROM public.feed_post_saves
      WHERE post_id = p_post_id AND user_id = v_uid;
    END IF;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_saves
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET saves_count = v_count
    WHERE id = p_post_id;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', v_count);
  ELSE
    UPDATE public.feed_posts
    SET saves_count = GREATEST(0, COALESCE(saves_count, 0) + CASE WHEN p_save THEN 1 ELSE -1 END)
    WHERE id = p_post_id
    RETURNING saves_count INTO v_count;

    RETURN jsonb_build_object('saved', p_save, 'saves_count', COALESCE(v_count, 0));
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_post_save(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_post_save(uuid, boolean) TO anon, authenticated;

-- 6. RPC: Persist Share count increment
DROP FUNCTION IF EXISTS public.increment_feed_post_shares(uuid);
CREATE OR REPLACE FUNCTION public.increment_feed_post_shares(
  p_post_id UUID
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_count INTEGER;
BEGIN
  UPDATE public.feed_posts
  SET shares_count = COALESCE(shares_count, 0) + 1
  WHERE id = p_post_id
  RETURNING shares_count INTO v_count;

  RETURN COALESCE(v_count, 0);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_feed_post_shares(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_feed_post_shares(uuid) TO anon, authenticated;
-- <<< END: Ngam/supabase/migrations/20261202_feed_interactions_per_user.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_feed_music_clip_trim.sql <<<
-- ==============================================================================
-- FEED & MUSIC: ADD CLIP START & DURATION TRIM COLUMNS FOR FEED MUSIC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_music_clip_trim.sql
-- ==============================================================================
-- Membolehkan admin & peniaga memilih bahagian lagu (start second + duration)
-- supaya lagu sama boleh digunakan pada bahagian & tempoh berbeza seperti TikTok.
-- ==============================================================================

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER;
-- <<< END: Ngam/supabase/migrations/20261202_feed_music_clip_trim.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_feed_short_code_and_reports.sql <<<
-- ==============================================================================
-- FEED & MUSIC: TIKTOK-STYLE SHORT VIDEO LINKS, MUSIC TRIM & POST REPORTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_feed_short_code_and_reports.sql
-- ==============================================================================
-- 1. Menambah kod pendek unik (`short_code`, cth: 7kP9mX2a) pada `feed_posts`
--    supaya pautan kongsi menjadi pendek & kemas seperti TikTok:
--    https://ngam.dev/v/7kP9mX2a (bukan UUID 36 aksara).
-- 2. Menjana automatik `short_code` untuk semua siaran baharu & sedia ada.
-- 3. Menambah lajur sokongan trim muzik & bisu audio asal video.
-- 4. Membina jadual `feed_post_reports` supaya butang Laporkan berfungsi penuh.
-- ==============================================================================

-- 1. Short code + music clip columns on feed_posts
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS short_code             TEXT,
  ADD COLUMN IF NOT EXISTS music_start_seconds    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS music_duration_seconds INTEGER,
  ADD COLUMN IF NOT EXISTS music_mute_original    BOOLEAN NOT NULL DEFAULT false;

ALTER TABLE public.feed_music_tracks
  ADD COLUMN IF NOT EXISTS clip_start_seconds INTEGER NOT NULL DEFAULT 0;

-- 2. Helper function to generate clean 8-char alphanumeric TikTok-like short codes
--    (omits confusing characters: 0, O, I, l)
CREATE OR REPLACE FUNCTION public.generate_feed_short_code(p_len INTEGER DEFAULT 8)
RETURNS TEXT
LANGUAGE plpgsql
VOLATILE
AS $$
DECLARE
  v_chars CONSTANT TEXT := '23456789abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ';
  v_code  TEXT := '';
  v_idx   INTEGER;
  v_tries INTEGER := 0;
BEGIN
  LOOP
    v_code := '';
    FOR i IN 1..p_len LOOP
      v_idx := 1 + floor(random() * length(v_chars))::int;
      v_code := v_code || substr(v_chars, v_idx, 1);
    END LOOP;

    IF NOT EXISTS (SELECT 1 FROM public.feed_posts WHERE short_code = v_code) THEN
      RETURN v_code;
    END IF;

    v_tries := v_tries + 1;
    IF v_tries > 20 THEN
      p_len := p_len + 1;
    END IF;
  END LOOP;
END;
$$;

-- Trigger to auto-assign short_code on INSERT if empty
CREATE OR REPLACE FUNCTION public.set_feed_post_short_code()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.short_code IS NULL OR btrim(NEW.short_code) = '' THEN
    NEW.short_code := public.generate_feed_short_code(8);
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_feed_posts_short_code ON public.feed_posts;
CREATE TRIGGER trg_feed_posts_short_code
  BEFORE INSERT ON public.feed_posts
  FOR EACH ROW
  EXECUTE FUNCTION public.set_feed_post_short_code();

-- Backfill short_code for all existing feed_posts
UPDATE public.feed_posts
SET short_code = public.generate_feed_short_code(8)
WHERE short_code IS NULL OR btrim(short_code) = '';

CREATE UNIQUE INDEX IF NOT EXISTS uq_feed_posts_short_code
  ON public.feed_posts (short_code)
  WHERE short_code IS NOT NULL;

-- 3. Feed Post Reports table (real persistence for Share Sheet -> Report)
CREATE TABLE IF NOT EXISTS public.feed_post_reports (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id     UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  reporter_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  reason      TEXT NOT NULL,
  details     TEXT,
  status      TEXT NOT NULL DEFAULT 'open',
  created_at  TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now())
);

CREATE INDEX IF NOT EXISTS idx_feed_post_reports_post ON public.feed_post_reports (post_id, created_at DESC);

ALTER TABLE public.feed_post_reports ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Anyone authenticated or anon can submit feed report" ON public.feed_post_reports;
CREATE POLICY "Anyone authenticated or anon can submit feed report"
  ON public.feed_post_reports FOR INSERT TO anon, authenticated
  WITH CHECK (true);

DROP POLICY IF EXISTS "Admins can view and manage feed reports" ON public.feed_post_reports;
CREATE POLICY "Admins can view and manage feed reports"
  ON public.feed_post_reports FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.users u
      WHERE u.id = auth.uid()
        AND LOWER(COALESCE(u.role, '')) IN ('admin', 'super_admin', 'superadmin')
    )
  );

GRANT INSERT ON public.feed_post_reports TO anon, authenticated;
GRANT SELECT, UPDATE, DELETE ON public.feed_post_reports TO authenticated;
-- <<< END: Ngam/supabase/migrations/20261202_feed_short_code_and_reports.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_fix_booking_overlap_court_id.sql <<<
-- ==============================================================================
-- HOTFIX: COURT BOOKING OVERLAP GUARD & NON-UUID STAFF_ID SAFE CAST
-- Tarikh : 2026-12-02
-- Fail   : 20261202_fix_booking_overlap_court_id.sql
-- ==============================================================================
-- Punca ralat:
--   Trigger `prevent_booking_overlap()` menjalankan `NULLIF(booking_metadata->>'staff_id', '')::uuid`.
--   Apabila tempahan gelanggang (Futsal/Badminton/Sukan) menghantar ID gelanggang bukan-UUID
--   (cth. `court_1764...`), Postgres melempar ralat `22P02: invalid input syntax for type uuid`
--   dan menyekat semua tempahan gelanggang.
--
-- Pembaikan:
--   1. Tambah `court_id` & `court_name` ke dalam RPC `get_booked_slots`.
--   2. Guna perbandingan teks selamat (tanpa paksaan `::uuid`) dalam `prevent_booking_overlap()`
--      serta asingkan semakan pertindihan mengikut gelanggang (`court_id` / `court_name`)
--      supaya Court 1 dan Court 2 pada masa yang sama tidak saling menyekat.
-- ==============================================================================

-- 1. Kemas kini RPC get_booked_slots untuk memulangkan court_id & court_name
CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'court_id',                 b.booking_metadata->>'court_id',
      'court_name',               b.booking_metadata->>'court_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND b.booking_date >= CURRENT_DATE
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM public;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

-- 2. Kemas kini trigger prevent_booking_overlap agar selamat untuk gelanggang & bukan-UUID
CREATE OR REPLACE FUNCTION public.prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_resource_id text;
  v_start       integer;
  v_end         integer;
  v_conflicts   integer;
  v_has_staff   boolean;
  v_is_court    boolean;
BEGIN
  -- Only guard active bookings.
  IF NEW.status NOT IN ('holding', 'pending', 'confirmed', 'in_progress') THEN
    RETURN NEW;
  END IF;

  -- Skip: service role / merchant-created (walk-ins, manual) bookings.
  IF v_uid IS NULL THEN RETURN NEW; END IF;
  IF NOT (
    NEW.customer_id = v_uid
    OR (NEW.booking_metadata->>'customer_auth_id') = v_uid::text
  ) THEN
    RETURN NEW;
  END IF;

  -- Skip: overnight stays (date-range based, handled by the app).
  IF NEW.booking_metadata ? 'nights_count' OR NEW.booking_metadata ? 'check_out_date' THEN
    RETURN NEW;
  END IF;

  v_start := public.booking_start_minutes(NEW.booking_time);
  IF v_start IS NULL THEN RETURN NEW; END IF;
  v_end := v_start + public.booking_duration_minutes(NEW.booking_metadata);

  -- Safe text resource key: court_id > staff_id (UUID or metadata text) > lower(court_name)
  v_is_court := (NEW.booking_metadata ? 'court_id') OR (NEW.booking_metadata ? 'court_name');
  v_resource_id := NULLIF(TRIM(COALESCE(
    NEW.booking_metadata->>'court_id',
    NEW.staff_id::text,
    NEW.booking_metadata->>'staff_id',
    CASE WHEN v_is_court THEN LOWER(COALESCE(NEW.booking_metadata->>'court_name', '')) ELSE NULL END
  )), '');

  IF v_resource_id IS NULL THEN
    -- "Any staff": only enforce when the business has no registered staff (single resource).
    SELECT EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = NEW.business_id AND tm.status = 'active'
    ) INTO v_has_staff;
    IF v_has_staff THEN RETURN NEW; END IF;
  END IF;

  SELECT count(*) INTO v_conflicts
  FROM public.bookings b
  WHERE b.business_id = NEW.business_id
    AND b.booking_date = NEW.booking_date
    AND b.id <> NEW.id
    AND b.status IN ('holding', 'pending', 'confirmed', 'in_progress')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes')
    AND NOT (b.booking_metadata ? 'nights_count')
    AND (
      v_resource_id IS NULL
      OR NULLIF(TRIM(COALESCE(
          b.booking_metadata->>'court_id',
          b.staff_id::text,
          b.booking_metadata->>'staff_id',
          CASE
            WHEN (b.booking_metadata ? 'court_id') OR (b.booking_metadata ? 'court_name')
            THEN LOWER(COALESCE(b.booking_metadata->>'court_name', ''))
            ELSE NULL
          END
        )), '') = v_resource_id
    )
    AND public.booking_start_minutes(b.booking_time) IS NOT NULL
    AND public.booking_start_minutes(b.booking_time) < v_end
    AND public.booking_start_minutes(b.booking_time)
        + public.booking_duration_minutes(b.booking_metadata) > v_start;

  IF v_conflicts > 0 THEN
    RAISE EXCEPTION 'SLOT_ALREADY_BOOKED: this time slot (and staff/court) is already taken'
      USING ERRCODE = '23505';
  END IF;

  RETURN NEW;
END;
$$;
-- <<< END: Ngam/supabase/migrations/20261202_fix_booking_overlap_court_id.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_fix_orders_source_delivery_constraint.sql <<<
-- ==============================================================================
-- PAYMENT: FIX ORDERS SOURCE DELIVERY CHECK CONSTRAINT FOR VOUCHER DISCOUNTS
-- Tarikh : 2026-12-02
-- Fail   : 20261202_fix_orders_source_delivery_constraint.sql
-- ==============================================================================
-- Punca bug:
--   `orders_source_check` sebelum ini hanya membenarkan:
--   ('pos', 'online', 'table', 'pre_order', 'takeaway').
--   Bila pelanggan membuat pesanan penghantaran kurier (`source = 'delivery'`),
--   INSERT gagal kekangan CHECK lalu klien jatuh ke fallback yang membuang
--   `discount_cents` & kolum penghantaran — menyebabkan DuitNow QR mengenakan
--   harga tanpa potongan baucar (cth: RM 22.63 bukannya RM 17.63).
-- ==============================================================================

DO $$
BEGIN
  ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_source_check;

  ALTER TABLE public.orders
    ADD CONSTRAINT orders_source_check
    CHECK (source IN ('pos', 'online', 'table', 'pre_order', 'takeaway', 'delivery'));
EXCEPTION
  WHEN OTHERS THEN
    RAISE NOTICE 'Could not update orders_source_check: %', SQLERRM;
END $$;

-- Pastikan kolum diskaun & penghantaran wujud pada jadual orders
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS discount_cents BIGINT NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shipping_fee NUMERIC(10, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS courier_name TEXT,
  ADD COLUMN IF NOT EXISTS shipping_service_id TEXT,
  ADD COLUMN IF NOT EXISTS shipping_courier_id TEXT;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261202_fix_orders_source_delivery_constraint.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_unpaid_order_1h_stock_hold.sql <<<
-- ==============================================================================
-- INVENTORY: 1-HOUR UNPAID ORDER STOCK HOLD & AUTO-RESTOCK
-- Tarikh : 2026-12-02
-- Fail   : 20261202_unpaid_order_1h_stock_hold.sql
-- ==============================================================================
-- Tujuan:
--   1. Menyediakan RPC SECURITY DEFINER `public.expire_unpaid_orders(p_hold_minutes)`
--      untuk membatalkan pesanan dalam talian yang masih belum dibayar selepas
--      tempoh tahanan (lalai: 60 minit / 1 jam) dan memulangkan stok secara atomik
--      melalui `public.restore_order_stock(id)`.
--   2. Menjadualkan tugasan `pg_cron` setiap 5 minit secara automatik (jika
--      extension `pg_cron` tersedia) supaya stok tetap dipulangkan walaupun
--      pelanggan menutup aplikasi/pelayar.
-- ==============================================================================

CREATE OR REPLACE FUNCTION public.expire_unpaid_orders(
  p_hold_minutes INTEGER DEFAULT 60
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_order RECORD;
  v_expired_count INTEGER := 0;
  v_restored_count INTEGER := 0;
  v_restore_res JSONB;
  v_hold_mins INTEGER := GREATEST(5, COALESCE(p_hold_minutes, 60));
  v_clean_notes TEXT;
  v_new_notes TEXT;
BEGIN
  FOR v_order IN
    SELECT id, notes
    FROM public.orders
    WHERE LOWER(COALESCE(status, '')) = 'pending'
      AND LOWER(COALESCE(payment_status, 'pending')) IN ('pending', 'unpaid')
      AND LOWER(COALESCE(source, 'online')) <> 'pos'
      AND LOWER(COALESCE(payment_method, '')) NOT IN ('cash', 'tunai', 'cod')
      AND created_at < (NOW() - make_interval(mins => v_hold_mins))
    ORDER BY created_at ASC
    LIMIT 100
    FOR UPDATE SKIP LOCKED
  LOOP
    v_clean_notes := TRIM(
      REGEXP_REPLACE(COALESCE(v_order.notes, ''), '\[Sebab Batal:[^\]]*\]', '', 'gi')
    );
    v_new_notes := CASE
      WHEN v_clean_notes = '' THEN '[Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
      ELSE v_clean_notes || ' [Sebab Batal: Tamat Tempoh Pembayaran 1 Jam (Auto-Expired)]'
    END;

    UPDATE public.orders
    SET status = 'cancelled',
        notes = v_new_notes
    WHERE id = v_order.id
      AND LOWER(COALESCE(status, '')) = 'pending'
      AND LOWER(COALESCE(payment_status, 'pending')) <> 'paid';

    IF FOUND THEN
      v_expired_count := v_expired_count + 1;
      v_restore_res := public.restore_order_stock(v_order.id);
      IF COALESCE((v_restore_res->>'ok')::BOOLEAN, FALSE) = TRUE
         AND COALESCE((v_restore_res->>'restored_products')::INTEGER, 0) > 0 THEN
        v_restored_count := v_restored_count + 1;
      END IF;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'ok', true,
    'hold_minutes', v_hold_mins,
    'expired_orders', v_expired_count,
    'restocked_orders', v_restored_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.expire_unpaid_orders(INTEGER) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.expire_unpaid_orders(INTEGER) TO authenticated, service_role;

-- Optional: schedule automatic 5-minute sweep via pg_cron when available
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule('ngam_expire_unpaid_orders_1h')
    WHERE EXISTS (
      SELECT 1 FROM cron.job WHERE jobname = 'ngam_expire_unpaid_orders_1h'
    );

    PERFORM cron.schedule(
      'ngam_expire_unpaid_orders_1h',
      '*/5 * * * *',
      'SELECT public.expire_unpaid_orders(60);'
    );
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    -- Ignore if pg_cron schema/permissions are unavailable on this tier
    NULL;
END $$;
-- <<< END: Ngam/supabase/migrations/20261202_unpaid_order_1h_stock_hold.sql >>>


-- >>> START: Ngam/supabase/migrations/20261202_user_personalization_profiles.sql <<<
-- ==============================================================================
-- USER & AUTH: USER PERSONALIZATION PROFILES TABLE & RLS SYNC
-- Tarikh : 2026-12-02
-- Fail   : 20261202_user_personalization_profiles.sql
-- ==============================================================================

-- 1. Jadual profil minat pengguna untuk sync susunan Home merentas peranti
CREATE TABLE IF NOT EXISTS public.user_personalization_profiles (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  category_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  shop_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  item_type_scores JSONB NOT NULL DEFAULT '{}'::jsonb,
  recent_products JSONB NOT NULL DEFAULT '{}'::jsonb,
  last_decay_ms BIGINT NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. GRANT asas untuk role authenticated (elak ralat 42501 permission denied)
GRANT USAGE ON SCHEMA public TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_personalization_profiles TO authenticated;

-- 3. Aktifkan RLS & polisi ketat (pengguna hanya boleh baca/ubah profil sendiri)
ALTER TABLE public.user_personalization_profiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_personalization_select_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_insert_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_update_own" ON public.user_personalization_profiles;
DROP POLICY IF EXISTS "user_personalization_delete_own" ON public.user_personalization_profiles;

DROP POLICY IF EXISTS "user_personalization_select_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_select_own"
  ON public.user_personalization_profiles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_insert_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_insert_own"
  ON public.user_personalization_profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_update_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_update_own"
  ON public.user_personalization_profiles
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_personalization_delete_own" ON public.user_personalization_profiles;
CREATE POLICY "user_personalization_delete_own"
  ON public.user_personalization_profiles
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

-- 4. Trigger kemas kini updated_at automatik
CREATE OR REPLACE FUNCTION public.touch_user_personalization_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_touch_user_personalization_updated_at
  ON public.user_personalization_profiles;

CREATE TRIGGER trg_touch_user_personalization_updated_at
  BEFORE UPDATE ON public.user_personalization_profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.touch_user_personalization_updated_at();

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261202_user_personalization_profiles.sql >>>


-- >>> START: Ngam/supabase/migrations/20261203_auto_promote_paid_holding_bookings.sql <<<
-- ==============================================================================
-- BOOKING: AUTO-PROMOTE PAID HOLDING BOOKINGS & ENABLE REALTIME
-- Tarikh : 2026-12-03
-- Fail   : 20261203_auto_promote_paid_holding_bookings.sql
-- ==============================================================================
-- Tujuan:
-- 1. Apabila webhook pembayaran CHIP mengesahkan bayaran tempahan (payment_status = 'paid')
--    tanpa menukar kolum status daripada 'holding' kepada 'pending', trigger ini secara
--    automatik menaiktaraf status tempahan kepada 'pending' supaya segera kelihatan di
--    aplikasi Ngam Business (tab Tempahan di halaman Pesanan & notifikasi peniaga).
-- 2. Membaiki semua rekod tempahan sedia ada yang sudah dibayar tetapi masih tersekat
--    pada status 'holding'.
-- 3. Memastikan jadual public.bookings mempunyai REPLICA IDENTITY FULL, didaftarkan dalam
--    penerbitan supabase_realtime, dan mempunyai kebenaran GRANT yang lengkap untuk authenticated.

-- 1. Trigger automatik: holding + payment_status='paid' -> pending
CREATE OR REPLACE FUNCTION public.auto_promote_paid_holding_booking()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay_status TEXT;
BEGIN
  v_pay_status := LOWER(COALESCE(NEW.booking_metadata->>'payment_status', ''));

  IF LOWER(COALESCE(NEW.status, '')) = 'holding' AND v_pay_status = 'paid' THEN
    NEW.status := 'pending';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_auto_promote_paid_holding_booking ON public.bookings;
CREATE TRIGGER trg_auto_promote_paid_holding_booking
  BEFORE INSERT OR UPDATE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.auto_promote_paid_holding_booking();

-- 2. Backfill satu kali: naiktaraf mana-mana tempahan sedia ada yang telah dibayar tetapi masih 'holding'
UPDATE public.bookings
SET status = 'pending'
WHERE LOWER(COALESCE(status, '')) = 'holding'
  AND LOWER(COALESCE(booking_metadata->>'payment_status', '')) = 'paid';

-- 3. Pastikan Realtime & kebenaran jadual public.bookings sentiasa aktif
ALTER TABLE public.bookings REPLICA IDENTITY FULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'bookings'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.bookings;
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.bookings TO authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261203_auto_promote_paid_holding_bookings.sql >>>


-- >>> START: Ngam/supabase/migrations/20261203_feed_interactions_reconcile_and_dedup.sql <<<
-- ==============================================================================
-- HOTFIX: RECONCILE FEED LIKES SAVES SHARES & DEDUPLICATE COMMENT LIKES
-- Tarikh : 2026-12-03
-- Fail   : 20261203_feed_interactions_reconcile_and_dedup.sql
-- ==============================================================================
-- Membaiki pepijat kiraan Like / Simpan / Komen / Kongsi yang melompat
-- (cth: mula 2 -> tekan naik 3 -> jatuh 1 -> buang terus 0):
--  1. Punca: lajur `likes_count` / `saves_count` lama menyimpan angka legasi
--     sebelum jadual `feed_post_likes` & `feed_post_saves` wujud, jadi bila
--     RPC kira `COUNT(*)` baris sebenar, angka melompat turun.
--  2. Tambah jadual per-user `feed_post_shares` & `feed_comment_likes` supaya
--     1 akaun = maksimum 1 like/simpan/kongsi/like-komen merentas telefon & laptop.
--  3. Pasang trigger automatik + selaraskan semula SEMUA kiraan sedia ada pada
--     `feed_posts` & `feed_comments` supaya 100% tepat dengan baris sebenar.
-- ==============================================================================

-- 1. Pastikan lajur kiraan wujud pada feed_posts & feed_comments
ALTER TABLE public.feed_posts
  ADD COLUMN IF NOT EXISTS likes_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS saves_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS shares_count   INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS comments_count INTEGER NOT NULL DEFAULT 0;

ALTER TABLE public.feed_comments
  ADD COLUMN IF NOT EXISTS likes_count    INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS liked_by_owner BOOLEAN NOT NULL DEFAULT FALSE;

-- 2. Pastikan jadual per-user likes, saves, shares & comment likes wujud
CREATE TABLE IF NOT EXISTS public.feed_post_likes (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_post_saves (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_post_shares (
  post_id    UUID NOT NULL REFERENCES public.feed_posts(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.feed_comment_likes (
  comment_id UUID NOT NULL REFERENCES public.feed_comments(id) ON DELETE CASCADE,
  user_id    UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT timezone('utc'::text, now()),
  PRIMARY KEY (comment_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_feed_post_likes_user ON public.feed_post_likes (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_saves_user ON public.feed_post_saves (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_post_shares_user ON public.feed_post_shares (user_id);
CREATE INDEX IF NOT EXISTS idx_feed_comment_likes_user ON public.feed_comment_likes (user_id);

-- 3. RLS & GRANT untuk jadual baharu
ALTER TABLE public.feed_post_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_post_saves ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_post_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.feed_comment_likes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own feed post likes" ON public.feed_post_likes;
CREATE POLICY "Users manage own feed post likes"
  ON public.feed_post_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed post saves" ON public.feed_post_saves;
CREATE POLICY "Users manage own feed post saves"
  ON public.feed_post_saves FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed post shares" ON public.feed_post_shares;
CREATE POLICY "Users manage own feed post shares"
  ON public.feed_post_shares FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "Users manage own feed comment likes" ON public.feed_comment_likes;
CREATE POLICY "Users manage own feed comment likes"
  ON public.feed_comment_likes FOR ALL TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

GRANT SELECT, INSERT, DELETE ON public.feed_post_likes TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_saves TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_post_shares TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.feed_comment_likes TO authenticated;

-- 4. RPC: Deduplicated per-user Share increment
DROP FUNCTION IF EXISTS public.increment_feed_post_shares(uuid);
CREATE OR REPLACE FUNCTION public.increment_feed_post_shares(
  p_post_id UUID
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_count INTEGER;
BEGIN
  IF v_uid IS NOT NULL THEN
    INSERT INTO public.feed_post_shares (post_id, user_id)
    VALUES (p_post_id, v_uid)
    ON CONFLICT (post_id, user_id) DO NOTHING;

    SELECT COUNT(*)::int INTO v_count
    FROM public.feed_post_shares
    WHERE post_id = p_post_id;

    UPDATE public.feed_posts
    SET shares_count = v_count
    WHERE id = p_post_id;

    RETURN COALESCE(v_count, 0);
  ELSE
    UPDATE public.feed_posts
    SET shares_count = COALESCE(shares_count, 0) + 1
    WHERE id = p_post_id
    RETURNING shares_count INTO v_count;

    RETURN COALESCE(v_count, 0);
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.increment_feed_post_shares(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.increment_feed_post_shares(uuid) TO anon, authenticated;

-- 5. RPC: Deduplicated per-user Comment Like toggle (kekalkan signature asal)
CREATE OR REPLACE FUNCTION public.toggle_feed_comment_like(
  p_comment_id UUID,
  p_delta      INTEGER,
  p_is_owner   BOOLEAN DEFAULT FALSE
)
RETURNS TABLE(likes_count INTEGER, liked_by_owner BOOLEAN)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid            UUID := auth.uid();
  v_should_like    BOOLEAN := (p_delta >= 0);
  v_actual_owner   BOOLEAN := FALSE;
  v_new_likes      INTEGER := 0;
  v_new_owner_like BOOLEAN := FALSE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  IF v_should_like THEN
    INSERT INTO public.feed_comment_likes (comment_id, user_id)
    VALUES (p_comment_id, v_uid)
    ON CONFLICT (comment_id, user_id) DO NOTHING;
  ELSE
    DELETE FROM public.feed_comment_likes
    WHERE comment_id = p_comment_id AND user_id = v_uid;
  END IF;

  IF p_is_owner THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.feed_comments fc
      JOIN public.feed_posts fp ON fp.id = fc.post_id
      JOIN public.businesses b ON b.id = fp.business_id
      WHERE fc.id = p_comment_id
        AND b.owner_user_id = v_uid
    ) INTO v_actual_owner;
  END IF;

  SELECT COUNT(*)::int INTO v_new_likes
  FROM public.feed_comment_likes
  WHERE comment_id = p_comment_id;

  UPDATE public.feed_comments fc
  SET
    likes_count = v_new_likes,
    liked_by_owner = CASE
      WHEN v_actual_owner THEN v_should_like
      ELSE COALESCE(fc.liked_by_owner, FALSE)
    END
  WHERE fc.id = p_comment_id
  RETURNING fc.likes_count, fc.liked_by_owner
  INTO v_new_likes, v_new_owner_like;

  RETURN QUERY SELECT COALESCE(v_new_likes, 0), COALESCE(v_new_owner_like, FALSE);
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.toggle_feed_comment_like(UUID, INTEGER, BOOLEAN) TO authenticated;

-- 6. Trigger automatik untuk pastikan semua kiraan sentiasa selaras 100%
CREATE OR REPLACE FUNCTION public.sync_feed_post_likes_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET likes_count = (
      SELECT COUNT(*)::int FROM public.feed_post_likes WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_likes_count ON public.feed_post_likes;
CREATE TRIGGER trg_sync_feed_post_likes_count
  AFTER INSERT OR DELETE ON public.feed_post_likes
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_likes_count();

CREATE OR REPLACE FUNCTION public.sync_feed_post_saves_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET saves_count = (
      SELECT COUNT(*)::int FROM public.feed_post_saves WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_saves_count ON public.feed_post_saves;
CREATE TRIGGER trg_sync_feed_post_saves_count
  AFTER INSERT OR DELETE ON public.feed_post_saves
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_saves_count();

CREATE OR REPLACE FUNCTION public.sync_feed_post_shares_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_post_id UUID := COALESCE(NEW.post_id, OLD.post_id);
BEGIN
  IF v_post_id IS NOT NULL THEN
    UPDATE public.feed_posts
    SET shares_count = (
      SELECT COUNT(*)::int FROM public.feed_post_shares WHERE post_id = v_post_id
    )
    WHERE id = v_post_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_post_shares_count ON public.feed_post_shares;
CREATE TRIGGER trg_sync_feed_post_shares_count
  AFTER INSERT OR DELETE ON public.feed_post_shares
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_post_shares_count();

CREATE OR REPLACE FUNCTION public.sync_feed_comment_likes_count()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_comment_id UUID := COALESCE(NEW.comment_id, OLD.comment_id);
BEGIN
  IF v_comment_id IS NOT NULL THEN
    UPDATE public.feed_comments
    SET likes_count = (
      SELECT COUNT(*)::int FROM public.feed_comment_likes WHERE comment_id = v_comment_id
    )
    WHERE id = v_comment_id;
  END IF;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_feed_comment_likes_count ON public.feed_comment_likes;
CREATE TRIGGER trg_sync_feed_comment_likes_count
  AFTER INSERT OR DELETE ON public.feed_comment_likes
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_feed_comment_likes_count();

-- 7. SELARASKAN SEMULA SEMUA KIRAAN LEGASI SEDIA ADA (Hapuskan angka hantu 2 -> 3 -> 1 -> 0!)
UPDATE public.feed_posts fp
SET
  likes_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_likes l WHERE l.post_id = fp.id
  ), 0),
  saves_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_saves s WHERE s.post_id = fp.id
  ), 0),
  shares_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_post_shares sh WHERE sh.post_id = fp.id
  ), 0),
  comments_count = COALESCE((
    SELECT COUNT(*)::int FROM public.feed_comments c WHERE c.post_id = fp.id
  ), 0);

UPDATE public.feed_comments fc
SET likes_count = COALESCE((
  SELECT COUNT(*)::int FROM public.feed_comment_likes cl WHERE cl.comment_id = fc.id
), 0);

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261203_feed_interactions_reconcile_and_dedup.sql >>>


-- >>> START: Ngam_Business/supabase/migrations/20261209_cash_drawer_shifts_history.sql <<<
-- ==============================================================================
-- ORDER: CASH DRAWER SHIFTS & Z-REPORT HISTORY
-- Tarikh : 2026-12-09
-- Fail   : 20261209_cash_drawer_shifts_history.sql
-- ==============================================================================

CREATE TABLE IF NOT EXISTS public.cash_drawer_shifts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  shift_ref TEXT NOT NULL,
  shift_name TEXT NOT NULL DEFAULT 'Syif Harian',
  daily_sequence INTEGER NOT NULL DEFAULT 1,
  shift_date DATE NOT NULL DEFAULT CURRENT_DATE,
  cashier_name TEXT NOT NULL DEFAULT 'Juruwang',
  cashier_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,

  opened_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  closed_at TIMESTAMPTZ,
  status TEXT NOT NULL DEFAULT 'closed' CHECK (status IN ('open', 'closed')),

  opening_float NUMERIC(12, 2) NOT NULL DEFAULT 0,
  cash_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  qr_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  card_sales NUMERIC(12, 2) NOT NULL DEFAULT 0,
  total_revenue NUMERIC(12, 2) NOT NULL DEFAULT 0,

  petty_cash_in NUMERIC(12, 2) NOT NULL DEFAULT 0,
  petty_cash_out NUMERIC(12, 2) NOT NULL DEFAULT 0,
  expected_cash NUMERIC(12, 2) NOT NULL DEFAULT 0,
  counted_cash NUMERIC(12, 2) NOT NULL DEFAULT 0,
  discrepancy NUMERIC(12, 2) NOT NULL DEFAULT 0,

  petty_cash_entries JSONB NOT NULL DEFAULT '[]'::jsonb,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  UNIQUE (business_id, shift_ref)
);

CREATE INDEX IF NOT EXISTS idx_cash_drawer_shifts_biz_date
  ON public.cash_drawer_shifts (business_id, shift_date DESC, opened_at DESC);

ALTER TABLE public.cash_drawer_shifts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "cash_drawer_shifts_biz_access" ON public.cash_drawer_shifts;
CREATE POLICY "cash_drawer_shifts_biz_access"
  ON public.cash_drawer_shifts
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = cash_drawer_shifts.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = cash_drawer_shifts.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(tm.status, 'active') <> 'inactive'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = cash_drawer_shifts.business_id
        AND b.owner_user_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.business_id = cash_drawer_shifts.business_id
        AND tm.user_id = auth.uid()
        AND COALESCE(tm.status, 'active') <> 'inactive'
    )
  );
-- <<< END: Ngam_Business/supabase/migrations/20261209_cash_drawer_shifts_history.sql >>>


-- >>> START: Ngam_Business/supabase/migrations/20261209_complete_malaysia_payroll_teams_sync.sql <<<
-- ==============================================================================
-- SECURITY PATCH: COMPLETE MALAYSIA PAYROLL, STAFF PAYSLIPS & NGAM TEAMS SYNC
-- Tarikh : 2026-12-09
-- Fail   : 20261209_complete_malaysia_payroll_teams_sync.sql
-- ==============================================================================

-- 1. Upgrade staff_payroll_settings with full Malaysia statutory & bank fields
CREATE TABLE IF NOT EXISTS public.staff_payroll_settings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  staff_id UUID NOT NULL REFERENCES public.team_members(id) ON DELETE CASCADE,
  base_salary NUMERIC(12, 2) NOT NULL DEFAULT 0,
  service_commission_rate NUMERIC(6, 2) NOT NULL DEFAULT 0,
  product_commission_rate NUMERIC(6, 2) NOT NULL DEFAULT 0,
  epf_enabled BOOLEAN NOT NULL DEFAULT false,
  socso_enabled BOOLEAN NOT NULL DEFAULT false,
  eis_enabled BOOLEAN NOT NULL DEFAULT false,
  bank_name TEXT,
  bank_account_number TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (business_id, staff_id)
);

ALTER TABLE public.staff_payroll_settings
  ADD COLUMN IF NOT EXISTS employment_type TEXT NOT NULL DEFAULT 'full_time',
  ADD COLUMN IF NOT EXISTS citizenship TEXT NOT NULL DEFAULT 'malaysian',
  ADD COLUMN IF NOT EXISTS age_group TEXT NOT NULL DEFAULT 'under_60',
  ADD COLUMN IF NOT EXISTS fixed_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS hourly_ot_rate NUMERIC(10, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS epf_employee_rate NUMERIC(5, 2) NOT NULL DEFAULT 11.0,
  ADD COLUMN IF NOT EXISTS pcb_enabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS pcb_monthly_override NUMERIC(10, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS hrdf_enabled BOOLEAN NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS marital_status TEXT NOT NULL DEFAULT 'single',
  ADD COLUMN IF NOT EXISTS children_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS epf_number TEXT,
  ADD COLUMN IF NOT EXISTS socso_number TEXT,
  ADD COLUMN IF NOT EXISTS tax_number TEXT,
  ADD COLUMN IF NOT EXISTS bank_account_holder TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

-- 2. Upgrade monthly_payrolls with employer totals, audit timestamps & period uniqueness
CREATE TABLE IF NOT EXISTS public.monthly_payrolls (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),
  year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
  total_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'draft',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.monthly_payrolls
  ADD COLUMN IF NOT EXISTS total_gross NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_deductions NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_net NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS total_employer_statutory NUMERIC(12, 2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS staff_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS approved_by UUID,
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS paid_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS payment_reference TEXT,
  ADD COLUMN IF NOT EXISTS notes TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now();

CREATE UNIQUE INDEX IF NOT EXISTS idx_monthly_payrolls_biz_period
  ON public.monthly_payrolls (business_id, year, month);

-- 3. Create per-staff immutable payslips table (bridges Ngam Business -> Ngam Teams safely)
CREATE TABLE IF NOT EXISTS public.staff_payslips (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payslip_ref TEXT NOT NULL,
  business_id UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  payroll_id UUID REFERENCES public.monthly_payrolls(id) ON DELETE SET NULL,
  staff_id UUID NOT NULL REFERENCES public.team_members(id) ON DELETE CASCADE,
  user_id UUID,
  staff_name TEXT NOT NULL DEFAULT 'Staff',
  staff_code TEXT NOT NULL DEFAULT 'STF-001',
  designation TEXT NOT NULL DEFAULT 'Staff',
  year INTEGER NOT NULL CHECK (year BETWEEN 2020 AND 2100),
  month INTEGER NOT NULL CHECK (month BETWEEN 1 AND 12),

  -- Earnings
  base_salary NUMERIC(12, 2) NOT NULL DEFAULT 0,
  fixed_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  service_commission NUMERIC(12, 2) NOT NULL DEFAULT 0,
  product_commission NUMERIC(12, 2) NOT NULL DEFAULT 0,
  overtime_hours NUMERIC(8, 2) NOT NULL DEFAULT 0,
  overtime_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,
  claims_reimbursement NUMERIC(12, 2) NOT NULL DEFAULT 0,
  tips_share NUMERIC(12, 2) NOT NULL DEFAULT 0,
  bonus_or_allowance NUMERIC(12, 2) NOT NULL DEFAULT 0,
  gross_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Attendance & Leave
  working_days_present INTEGER NOT NULL DEFAULT 0,
  unpaid_leave_days NUMERIC(6, 2) NOT NULL DEFAULT 0,
  unpaid_leave_deduction NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Employee Deductions (Malaysia Statutory + Others)
  epf_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  socso_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  eis_employee NUMERIC(12, 2) NOT NULL DEFAULT 0,
  pcb_tax NUMERIC(12, 2) NOT NULL DEFAULT 0,
  penalty_or_deduction NUMERIC(12, 2) NOT NULL DEFAULT 0,
  total_deductions NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Employer Statutory Contributions
  epf_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  socso_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  eis_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  hrdf_employer NUMERIC(12, 2) NOT NULL DEFAULT 0,
  employer_total_cost NUMERIC(12, 2) NOT NULL DEFAULT 0,

  -- Final Payout & Bank Snapshot
  net_pay NUMERIC(12, 2) NOT NULL DEFAULT 0,
  bank_name TEXT,
  bank_account_masked TEXT,
  epf_number TEXT,
  socso_number TEXT,
  tax_number TEXT,

  -- Lifecycle & Staff Acknowledgment
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'approved', 'paid')),
  payment_reference TEXT,
  approved_at TIMESTAMPTZ,
  paid_at TIMESTAMPTZ,
  acknowledged_at TIMESTAMPTZ,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),

  UNIQUE (business_id, staff_id, year, month)
);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_biz_period
  ON public.staff_payslips (business_id, year DESC, month DESC);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_user_status
  ON public.staff_payslips (user_id, status, year DESC, month DESC);

CREATE INDEX IF NOT EXISTS idx_staff_payslips_staff_id
  ON public.staff_payslips (staff_id, year DESC, month DESC);

-- 4. Helper function: checks if current user is business owner or active admin/manager
CREATE OR REPLACE FUNCTION public.is_business_payroll_manager(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id AND b.owner_user_id = auth.uid()
  )
  OR EXISTS (
    SELECT 1 FROM public.team_members tm
    WHERE tm.business_id = p_business_id
      AND tm.user_id = auth.uid()
      AND tm.status = 'active'
      AND lower(COALESCE(tm.role, '')) IN ('owner', 'admin', 'manager', 'hr')
  );
$$;

-- 5. Enable strict Row Level Security (RLS) on all payroll tables
ALTER TABLE public.staff_payroll_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_payrolls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_payslips ENABLE ROW LEVEL SECURITY;

-- 5a. staff_payroll_settings policies
DROP POLICY IF EXISTS "payroll_settings_manager_all" ON public.staff_payroll_settings;
CREATE POLICY "payroll_settings_manager_all"
  ON public.staff_payroll_settings
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

DROP POLICY IF EXISTS "payroll_settings_staff_select_own" ON public.staff_payroll_settings;
CREATE POLICY "payroll_settings_staff_select_own"
  ON public.staff_payroll_settings
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.team_members tm
      WHERE tm.id = staff_payroll_settings.staff_id
        AND tm.user_id = auth.uid()
        AND tm.status != 'inactive'
    )
  );

-- 5b. monthly_payrolls policies (MANAGERS ONLY — staff never see company-wide totals!)
DROP POLICY IF EXISTS "monthly_payrolls_manager_all" ON public.monthly_payrolls;
CREATE POLICY "monthly_payrolls_manager_all"
  ON public.monthly_payrolls
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

-- 5c. staff_payslips policies
DROP POLICY IF EXISTS "staff_payslips_manager_all" ON public.staff_payslips;
CREATE POLICY "staff_payslips_manager_all"
  ON public.staff_payslips
  FOR ALL
  TO authenticated
  USING (public.is_business_payroll_manager(business_id))
  WITH CHECK (public.is_business_payroll_manager(business_id));

DROP POLICY IF EXISTS "staff_payslips_staff_select_own_published" ON public.staff_payslips;
CREATE POLICY "staff_payslips_staff_select_own_published"
  ON public.staff_payslips
  FOR SELECT
  TO authenticated
  USING (
    status IN ('approved', 'paid')
    AND (
      user_id = auth.uid()
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.id = staff_payslips.staff_id
          AND tm.user_id = auth.uid()
          AND tm.status != 'inactive'
      )
    )
  );

-- 6. Secure RPC: Staff acknowledges receipt of their own published payslip in Ngam Teams
CREATE OR REPLACE FUNCTION public.acknowledge_my_payslip(p_payslip_id UUID)
RETURNS TIMESTAMPTZ
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_now TIMESTAMPTZ := now();
  v_updated UUID;
BEGIN
  UPDATE public.staff_payslips sp
  SET acknowledged_at = COALESCE(sp.acknowledged_at, v_now),
      updated_at = v_now
  WHERE sp.id = p_payslip_id
    AND sp.status IN ('approved', 'paid')
    AND (
      sp.user_id = auth.uid()
      OR EXISTS (
        SELECT 1 FROM public.team_members tm
        WHERE tm.id = sp.staff_id
          AND tm.user_id = auth.uid()
          AND tm.status != 'inactive'
      )
    )
  RETURNING sp.id INTO v_updated;

  IF v_updated IS NULL THEN
    RAISE EXCEPTION 'Payslip not found or access denied';
  END IF;

  RETURN v_now;
END;
$$;

GRANT EXECUTE ON FUNCTION public.acknowledge_my_payslip(UUID) TO authenticated;
-- <<< END: Ngam_Business/supabase/migrations/20261209_complete_malaysia_payroll_teams_sync.sql >>>


-- >>> START: Ngam_Business/supabase/migrations/20261211_business_kyc_verification.sql <<<
-- ==============================================================================
-- SECURITY PATCH: BUSINESS KYC VERIFICATION (SSM / IC) WITH PRIVATE DOCUMENT STORAGE
-- Tarikh : 2026-12-11
-- Fail   : 20261211_business_kyc_verification.sql
-- ==============================================================================
-- Ciri keselamatan:
--  * Dokumen disimpan dalam bucket PERIBADI `kyc-documents` (public = false).
--  * Pemilik hanya boleh muat naik / lihat fail dalam folder `<auth.uid()>/...`.
--  * Super admin boleh lihat SEMUA fail (melalui signed URL jangka pendek).
--  * Pemilik TIDAK boleh ubah status / semakan sendiri (dikuatkuasakan trigger).
--  * Pelanggan hanya nampak `businesses.kyc_status` (lencana), tiada data peribadi.
-- ==============================================================================

-- 1. HELPER: IS SUPER ADMIN -----------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
    WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
  );
$$;

-- 2. TABLE ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.business_kyc (
  business_id       UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  owner_user_id     UUID NOT NULL,
  entity_type       TEXT NOT NULL CHECK (entity_type IN ('individual', 'ssm')),
  owner_full_name   TEXT NOT NULL,
  ic_number         TEXT NOT NULL,
  ssm_number        TEXT,
  ic_front_path     TEXT,
  ic_back_path      TEXT,
  selfie_path       TEXT,
  ssm_cert_path     TEXT,
  status            TEXT NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'verified', 'rejected')),
  reject_reason     TEXT,
  reviewed_by       UUID,
  reviewed_at       TIMESTAMPTZ,
  submitted_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT kyc_ssm_requires_number CHECK (entity_type <> 'ssm' OR COALESCE(ssm_number, '') <> '')
);

CREATE INDEX IF NOT EXISTS idx_business_kyc_status ON public.business_kyc(status);

ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS kyc_status TEXT NOT NULL DEFAULT 'unverified'
  CHECK (kyc_status IN ('unverified', 'pending', 'verified', 'rejected'));

-- 3. RLS ------------------------------------------------------------------------
ALTER TABLE public.business_kyc ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "kyc owner select" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc owner insert" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc owner update" ON public.business_kyc;
DROP POLICY IF EXISTS "kyc super admin all" ON public.business_kyc;

DROP POLICY IF EXISTS "kyc owner select" ON public.business_kyc;
CREATE POLICY "kyc owner select" ON public.business_kyc FOR SELECT TO authenticated
  USING (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "kyc owner insert" ON public.business_kyc;
CREATE POLICY "kyc owner insert" ON public.business_kyc FOR INSERT TO authenticated
  WITH CHECK (
    owner_user_id = auth.uid()
    AND EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = business_id AND b.owner_user_id = auth.uid())
  );

-- Pemilik hanya boleh kemaskini selagi belum disahkan (pending / rejected)
DROP POLICY IF EXISTS "kyc owner update" ON public.business_kyc;
CREATE POLICY "kyc owner update" ON public.business_kyc FOR UPDATE TO authenticated
  USING (owner_user_id = auth.uid() AND status IN ('pending', 'rejected'))
  WITH CHECK (owner_user_id = auth.uid());

DROP POLICY IF EXISTS "kyc super admin all" ON public.business_kyc;
CREATE POLICY "kyc super admin all" ON public.business_kyc FOR ALL TO authenticated
  USING (public.is_super_admin()) WITH CHECK (public.is_super_admin());

-- 4. TRIGGER: PEMILIK TIDAK BOLEH SELF-APPROVE -----------------------------------
CREATE OR REPLACE FUNCTION public.business_kyc_guard()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NOT public.is_super_admin() THEN
    NEW.owner_user_id := COALESCE(OLD.owner_user_id, auth.uid());
    NEW.status        := 'pending';
    NEW.reject_reason := NULL;
    NEW.reviewed_by   := NULL;
    NEW.reviewed_at   := NULL;
  ELSE
    IF NEW.status IN ('verified', 'rejected') THEN
      NEW.reviewed_by := auth.uid();
      NEW.reviewed_at := now();
    END IF;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_business_kyc_guard ON public.business_kyc;
CREATE TRIGGER trg_business_kyc_guard
  BEFORE INSERT OR UPDATE ON public.business_kyc
  FOR EACH ROW EXECUTE FUNCTION public.business_kyc_guard();

-- 5. TRIGGER: SYNC LENCANA KE businesses.kyc_status ------------------------------
CREATE OR REPLACE FUNCTION public.business_kyc_sync_status()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  UPDATE public.businesses SET kyc_status = NEW.status WHERE id = NEW.business_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_business_kyc_sync ON public.business_kyc;
CREATE TRIGGER trg_business_kyc_sync
  AFTER INSERT OR UPDATE OF status ON public.business_kyc
  FOR EACH ROW EXECUTE FUNCTION public.business_kyc_sync_status();

-- Halang pemilik ubah kyc_status terus pada jadual businesses
CREATE OR REPLACE FUNCTION public.businesses_protect_kyc_status()
RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public
AS $$
BEGIN
  IF NEW.kyc_status IS DISTINCT FROM OLD.kyc_status
     AND NOT public.is_super_admin()
     AND pg_trigger_depth() <= 1 THEN
    NEW.kyc_status := OLD.kyc_status;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_businesses_protect_kyc ON public.businesses;
CREATE TRIGGER trg_businesses_protect_kyc
  BEFORE UPDATE ON public.businesses
  FOR EACH ROW EXECUTE FUNCTION public.businesses_protect_kyc_status();

-- 6. PRIVATE STORAGE BUCKET -----------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('kyc-documents', 'kyc-documents', false, 8388608,
        ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = 8388608,
      allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf'];

DROP POLICY IF EXISTS "kyc docs owner insert" ON storage.objects;
DROP POLICY IF EXISTS "kyc docs owner select" ON storage.objects;
DROP POLICY IF EXISTS "kyc docs super admin all" ON storage.objects;

DROP POLICY IF EXISTS "kyc docs owner insert" ON storage.objects;
CREATE POLICY "kyc docs owner insert" ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'kyc-documents' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "kyc docs owner select" ON storage.objects;
CREATE POLICY "kyc docs owner select" ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'kyc-documents' AND (storage.foldername(name))[1] = auth.uid()::text);

DROP POLICY IF EXISTS "kyc docs super admin all" ON storage.objects;
CREATE POLICY "kyc docs super admin all" ON storage.objects FOR ALL TO authenticated
  USING (bucket_id = 'kyc-documents' AND public.is_super_admin())
  WITH CHECK (bucket_id = 'kyc-documents' AND public.is_super_admin());
-- Tiada polisi UPDATE/DELETE untuk pemilik: fail tidak boleh diganti senyap selepas dihantar.
-- Muat naik semula menggunakan nama fail baharu (timestamp).
-- <<< END: Ngam_Business/supabase/migrations/20261211_business_kyc_verification.sql >>>


-- >>> START: Ngam_Business/supabase/migrations/20261211_kyc_consent_licence_admin_access.sql <<<
-- ==============================================================================
-- SECURITY PATCH: KYC CONSENT (PDPA), INDUSTRY LICENCE & SUPER ADMIN ACCESS TO COMPLIANCE
-- Tarikh : 2026-12-11
-- Fail   : 20261211_kyc_consent_licence_admin_access.sql
-- ==============================================================================

-- 1. PERSETUJUAN PDPA & LESEN INDUSTRI
ALTER TABLE public.business_kyc ADD COLUMN IF NOT EXISTS consent_at TIMESTAMPTZ;
ALTER TABLE public.business_kyc ADD COLUMN IF NOT EXISTS licence_no TEXT;

-- 2. SUPER ADMIN BOLEH BACA business_compliance (untuk semakan nama akaun bank)
DROP POLICY IF EXISTS "super admin read compliance" ON public.business_compliance;
CREATE POLICY "super admin read compliance" ON public.business_compliance
  FOR SELECT TO authenticated USING (public.is_super_admin());

-- 3. HELPER PELAYAN: LAYAK PAYOUT HANYA JIKA KYC DISAHKAN
--    Gunakan fungsi ini dalam mana-mana RPC / policy / edge function payout.
CREATE OR REPLACE FUNCTION public.can_request_payout(p_business_id UUID)
RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.businesses b
    WHERE b.id = p_business_id
      AND b.kyc_status = 'verified'
      AND (b.owner_user_id = auth.uid() OR public.is_super_admin())
  );
$$;
-- <<< END: Ngam_Business/supabase/migrations/20261211_kyc_consent_licence_admin_access.sql >>>


-- >>> START: Ngam_Business/supabase/migrations/20261213_stay_room_secrets_rls_rpc.sql <<<
-- ==============================================================================
-- SECURITY PATCH: ISOLATE STAY ROOM CHECKIN SECRETS WITH RLS & RPC
-- Tarikh : 2026-12-13
-- Fail   : 20261213_stay_room_secrets_rls_rpc.sql
-- ==============================================================================
-- Tujuan:
--  * Asingkan PIN pintu, kod lockbox & kata laluan Wi-Fi daripada
--    `business_settings.operating_hours` (yang boleh dibaca awam oleh PWA).
--  * Simpan dalam jadual `stay_room_secrets` dengan RLS ketat (pemilik &
--    super_admin sahaja).
--  * Pelanggan hanya boleh dapat PIN melalui RPC `get_booking_checkin_secrets`
--    selepas tempahan disahkan & masuk tetingkap masa daftar masuk.
-- ==============================================================================

-- 1. JADUAL RAHSIA BILIK / CHECK-IN --------------------------------------------
CREATE TABLE IF NOT EXISTS public.stay_room_secrets (
  business_id     UUID PRIMARY KEY REFERENCES public.businesses(id) ON DELETE CASCADE,
  checkin_secrets JSONB NOT NULL DEFAULT '{}'::jsonb,
  room_secrets    JSONB NOT NULL DEFAULT '{}'::jsonb,
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE public.stay_room_secrets ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "stay secrets owner all" ON public.stay_room_secrets;
DROP POLICY IF EXISTS "stay secrets super admin all" ON public.stay_room_secrets;

CREATE POLICY "stay secrets owner all"
  ON public.stay_room_secrets
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = stay_room_secrets.business_id
        AND b.owner_user_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.businesses b
      WHERE b.id = stay_room_secrets.business_id
        AND b.owner_user_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "stay secrets super admin all" ON public.stay_room_secrets;
CREATE POLICY "stay secrets super admin all"
  ON public.stay_room_secrets
  FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- 2. MIGRASI DATA SEDIA ADA & BERSIHKAN business_settings ----------------------
DO $$
DECLARE
  rec RECORD;
  cc JSONB;
  rooms JSONB;
  r JSONB;
  u JSONB;
  cleaned_rooms JSONB;
  cleaned_units JSONB;
  r_secrets JSONB;
  u_secrets JSONB;
  c_secrets JSONB;
  rid TEXT;
  uno TEXT;
BEGIN
  FOR rec IN
    SELECT business_id, operating_hours
    FROM public.business_settings
    WHERE operating_hours IS NOT NULL
      AND (operating_hours ? 'checkin_config' OR operating_hours ? 'rooms')
  LOOP
    cc := COALESCE(rec.operating_hours->'checkin_config', '{}'::jsonb);
    c_secrets := jsonb_strip_nulls(jsonb_build_object(
      'access_code', cc->>'access_code',
      'lockbox_code', cc->>'lockbox_code',
      'lockbox_location', cc->>'lockbox_location',
      'wifi_password', cc->>'wifi_password',
      'unlock_before_minutes', COALESCE((cc->>'unlock_before_minutes')::int, 120)
    ));

    r_secrets := '{}'::jsonb;
    cleaned_rooms := '[]'::jsonb;
    rooms := COALESCE(rec.operating_hours->'rooms', '[]'::jsonb);

    IF jsonb_typeof(rooms) = 'array' THEN
      FOR r IN SELECT * FROM jsonb_array_elements(rooms)
      LOOP
        rid := COALESCE(NULLIF(r->>'id', ''), r->>'name');
        u_secrets := '{}'::jsonb;
        cleaned_units := '[]'::jsonb;

        IF jsonb_typeof(r->'unit_list') = 'array' THEN
          FOR u IN SELECT * FROM jsonb_array_elements(r->'unit_list')
          LOOP
            uno := COALESCE(u->>'unit_no', '');
            IF uno <> '' AND (u ? 'pin' OR u ? 'lockbox_code' OR u ? 'lockbox_location') THEN
              u_secrets := u_secrets || jsonb_build_object(
                uno,
                jsonb_strip_nulls(jsonb_build_object(
                  'pin', u->>'pin',
                  'lockbox_code', u->>'lockbox_code',
                  'lockbox_location', u->>'lockbox_location'
                ))
              );
            END IF;
            cleaned_units := cleaned_units || jsonb_build_array(
              u - 'pin' - 'lockbox_code' - 'lockbox_location'
            );
          END LOOP;
        END IF;

        IF rid IS NOT NULL AND rid <> '' AND (
          r ? 'pin' OR r ? 'lockbox_code' OR r ? 'lockbox_location' OR u_secrets <> '{}'::jsonb
        ) THEN
          r_secrets := r_secrets || jsonb_build_object(
            rid,
            jsonb_strip_nulls(jsonb_build_object(
              'pin', r->>'pin',
              'lockbox_code', r->>'lockbox_code',
              'lockbox_location', r->>'lockbox_location',
              'units', CASE WHEN u_secrets <> '{}'::jsonb THEN u_secrets ELSE NULL END
            ))
          );
        END IF;

        cleaned_rooms := cleaned_rooms || jsonb_build_array(
          (r - 'pin' - 'lockbox_code' - 'lockbox_location')
          || CASE WHEN jsonb_typeof(r->'unit_list') = 'array'
                  THEN jsonb_build_object('unit_list', cleaned_units)
                  ELSE '{}'::jsonb END
        );
      END LOOP;
    END IF;

    IF c_secrets <> '{}'::jsonb OR r_secrets <> '{}'::jsonb THEN
      INSERT INTO public.stay_room_secrets (business_id, checkin_secrets, room_secrets, updated_at)
      VALUES (rec.business_id, c_secrets, r_secrets, now())
      ON CONFLICT (business_id) DO UPDATE
        SET checkin_secrets = stay_room_secrets.checkin_secrets || EXCLUDED.checkin_secrets,
            room_secrets = stay_room_secrets.room_secrets || EXCLUDED.room_secrets,
            updated_at = now();
    END IF;

    UPDATE public.business_settings
    SET operating_hours = operating_hours
      || CASE WHEN operating_hours ? 'checkin_config'
              THEN jsonb_build_object('checkin_config', cc - 'access_code' - 'lockbox_code' - 'lockbox_location' - 'wifi_password')
              ELSE '{}'::jsonb END
      || CASE WHEN jsonb_typeof(rooms) = 'array'
              THEN jsonb_build_object('rooms', cleaned_rooms)
              ELSE '{}'::jsonb END
    WHERE business_id = rec.business_id;
  END LOOP;
END $$;

-- 3. RPC SELAMAT: PELANGGAN DAPAT PIN HANYA BILA SAH & MASUK MASA --------------
CREATE OR REPLACE FUNCTION public.get_booking_checkin_secrets(p_booking_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_booking RECORD;
  v_secrets RECORD;
  v_is_owner BOOLEAN := false;
  v_unlock_mins INT := 120;
  v_checkin_ts TIMESTAMP;
  v_now_my TIMESTAMP := (now() AT TIME ZONE 'Asia/Kuala_Lumpur');
  v_room_id TEXT;
  v_room_sec JSONB;
  v_meta JSONB;
  v_paid BOOLEAN;
BEGIN
  SELECT b.*, biz.owner_user_id
  INTO v_booking
  FROM public.bookings b
  JOIN public.businesses biz ON biz.id = b.business_id
  WHERE b.id = p_booking_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_found');
  END IF;

  v_is_owner := (v_booking.owner_user_id = auth.uid()) OR public.is_super_admin();

  IF NOT v_is_owner AND v_booking.customer_id IS DISTINCT FROM auth.uid() THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'forbidden');
  END IF;

  v_meta := COALESCE(v_booking.booking_metadata, '{}'::jsonb);
  v_paid := lower(COALESCE(v_meta->>'payment_status', '')) = 'paid';

  IF NOT v_is_owner AND v_booking.status NOT IN ('confirmed', 'completed') AND NOT v_paid THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'not_confirmed');
  END IF;

  SELECT * INTO v_secrets
  FROM public.stay_room_secrets
  WHERE business_id = v_booking.business_id;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('unlocked', false, 'reason', 'no_secrets');
  END IF;

  v_unlock_mins := COALESCE((v_secrets.checkin_secrets->>'unlock_before_minutes')::int, 120);

  -- Kira masa daftar masuk (waktu Malaysia)
  BEGIN
    v_checkin_ts := (v_booking.booking_date::text || ' ' || COALESCE(NULLIF(substring(v_booking.booking_time from '^\d{1,2}:\d{2}'), ''), '15:00'))::timestamp;
  EXCEPTION WHEN OTHERS THEN
    v_checkin_ts := (v_booking.booking_date::text || ' 15:00')::timestamp;
  END;

  IF NOT v_is_owner AND v_now_my < (v_checkin_ts - make_interval(mins => v_unlock_mins)) THEN
    RETURN jsonb_build_object(
      'unlocked', false,
      'reason', 'too_early',
      'unlock_at', (v_checkin_ts - make_interval(mins => v_unlock_mins))
    );
  END IF;

  v_room_id := COALESCE(NULLIF(v_meta->>'room_id', ''), NULLIF(v_booking.staff_id::text, ''), '');
  v_room_sec := COALESCE(v_secrets.room_secrets->v_room_id, '{}'::jsonb);

  RETURN jsonb_build_object(
    'unlocked', true,
    'access_code', COALESCE(NULLIF(v_meta->>'checkin_access_code', ''), v_room_sec->>'pin', v_secrets.checkin_secrets->>'access_code'),
    'lockbox_code', COALESCE(v_room_sec->>'lockbox_code', v_secrets.checkin_secrets->>'lockbox_code'),
    'lockbox_location', COALESCE(v_room_sec->>'lockbox_location', v_secrets.checkin_secrets->>'lockbox_location'),
    'wifi_password', v_secrets.checkin_secrets->>'wifi_password',
    'unit_secrets', COALESCE(v_room_sec->'units', '{}'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booking_checkin_secrets(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_checkin_secrets(UUID) TO authenticated;
-- <<< END: Ngam_Business/supabase/migrations/20261213_stay_room_secrets_rls_rpc.sql >>>


-- >>> START: Ngam/supabase/migrations/20261215_security_hardening_users_bookings.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261215_security_hardening_users_bookings.sql >>>


-- >>> START: Ngam/supabase/migrations/20261215_security_lock_financial_tables.sql <<<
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
-- <<< END: Ngam/supabase/migrations/20261215_security_lock_financial_tables.sql >>>


-- >>> START: Ngam/supabase/migrations/20261215_security_lock_risky_rpcs.sql <<<
-- ==============================================================================
-- SECURITY PATCH: LOCK RISKY RPCS (STOCK MANIPULATION, INVOICES, USER BOOTSTRAP)
-- Tarikh : 2026-12-15
-- Fail   : 20261215_security_lock_risky_rpcs.sql
-- ==============================================================================
-- Masalah: deduct_order_stock / restore_order_stock adalah SECURITY DEFINER dan
-- boleh dipanggil oleh sesiapa yang log masuk dengan UUID pesanan MANA-MANA kedai
-- (boleh kosongkan / tambah stok kedai orang lain). generate_monthly_invoices dan
-- ensure_user_in_public_users pula boleh dipanggil melalui API awam.
-- Penyelesaian: bungkus (wrapper) dengan semakan pemilik, kekalkan nama & tandatangan
-- fungsi supaya app, trigger dan webhook sedia ada tidak terjejas.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Pembantu: adakah pemanggil dibenarkan mengurus stok pesanan ini?
CREATE OR REPLACE FUNCTION public._can_manage_order_stock(p_order_id UUID, p_allow_customer BOOLEAN)
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  -- Konteks server (webhook service_role, pg_cron, SQL Editor, trigger dalaman): dibenarkan
  IF COALESCE(auth.role(), '') NOT IN ('authenticated', 'anon') THEN
    RETURN TRUE;
  END IF;
  IF v_uid IS NULL THEN
    RETURN FALSE;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.id = p_order_id
      AND (
        o.owner_user_id = v_uid
        OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = o.business_id AND b.owner_user_id = v_uid)
        OR public.is_active_staff_of(o.business_id)
        OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = v_uid AND ur.role = 'super_admin')
        OR (p_allow_customer AND o.customer_id = v_uid)
      )
  );
END;
$$;
REVOKE ALL ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._can_manage_order_stock(UUID, BOOLEAN) TO authenticated, service_role;

-- 2. Pindahkan fungsi asal kepada *_impl (sekali sahaja) & pasang wrapper berpengawal
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_deduct_order_stock_impl') THEN
    ALTER FUNCTION public.deduct_order_stock(UUID) RENAME TO _deduct_order_stock_impl;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                 WHERE n.nspname = 'public' AND p.proname = '_restore_order_stock_impl') THEN
    ALTER FUNCTION public.restore_order_stock(UUID) RENAME TO _restore_order_stock_impl;
  END IF;
END $$;

REVOKE ALL ON FUNCTION public._deduct_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._restore_order_stock_impl(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._deduct_order_stock_impl(UUID) TO service_role;
GRANT EXECUTE ON FUNCTION public._restore_order_stock_impl(UUID) TO service_role;

CREATE OR REPLACE FUNCTION public.deduct_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public._can_manage_order_stock(p_order_id, FALSE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._deduct_order_stock_impl(p_order_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.restore_order_stock(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Pelanggan dibenarkan kerana pembatalan pesanan sendiri mencetuskan trigger auto-restore
  IF NOT public._can_manage_order_stock(p_order_id, TRUE) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'forbidden');
  END IF;
  RETURN public._restore_order_stock_impl(p_order_id);
END;
$$;

REVOKE ALL ON FUNCTION public.deduct_order_stock(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.restore_order_stock(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.deduct_order_stock(UUID) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.restore_order_stock(UUID) TO authenticated, service_role;

-- 3. Fungsi dalaman: bukan untuk dipanggil melalui API client
DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.generate_monthly_invoices(DATE) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.generate_monthly_invoices(DATE) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

DO $$
BEGIN
  EXECUTE 'REVOKE ALL ON FUNCTION public.ensure_user_in_public_users(UUID) FROM PUBLIC, anon, authenticated';
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.ensure_user_in_public_users(UUID) TO service_role';
EXCEPTION WHEN undefined_function THEN NULL;
END $$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261215_security_lock_risky_rpcs.sql >>>


-- >>> START: Ngam/supabase/migrations/20261216_homestay_multinight_booked_slots_fix.sql <<<
-- ==============================================================================
-- BOOKING: FIX MULTI-NIGHT HOMESTAY OVERLAP & ROOM_ID IN GET_BOOKED_SLOTS
-- Tarikh : 2026-12-16
-- Fail   : 20261216_homestay_multinight_booked_slots_fix.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pulangkan `room_id` & `room_name` dalam RPC `get_booked_slots` supaya homestay
--    berbilang unit/bilik dapat menyekat unit yang tepat secara berasingan.
-- 2. Sertakan penginapan bermalam yang sedang berlangsung (check-in semalam atau
--    sebelumnya tetapi `check_out_date > CURRENT_DATE`) supaya malam yang masih
--    dihuni TIDAK terbuka untuk tempahan berganda (double-booking).
-- Idempotent: selamat dijalankan berulang kali.

CREATE OR REPLACE FUNCTION public.get_booked_slots(p_business_id uuid)
RETURNS TABLE (
  id               uuid,
  booking_date     date,
  booking_time     varchar,
  staff_id         uuid,
  status           varchar,
  created_at       timestamptz,
  booking_metadata jsonb
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    b.id,
    b.booking_date,
    b.booking_time::varchar,
    b.staff_id,
    b.status::varchar,
    b.created_at,
    jsonb_build_object(
      'provider_name',            b.booking_metadata->>'provider_name',
      'court_id',                 b.booking_metadata->>'court_id',
      'court_name',               b.booking_metadata->>'court_name',
      'room_id',                  b.booking_metadata->>'room_id',
      'room_name',                b.booking_metadata->>'room_name',
      'staff_id',                 b.booking_metadata->>'staff_id',
      'estimated_duration_mins',  b.booking_metadata->'estimated_duration_mins',
      'duration_hours',           b.booking_metadata->'duration_hours',
      'nights_count',             b.booking_metadata->'nights_count',
      'check_in_date',            b.booking_metadata->>'check_in_date',
      'check_out_date',           b.booking_metadata->>'check_out_date'
    )
  FROM public.bookings b
  WHERE b.business_id = p_business_id
    AND (
      b.booking_date >= CURRENT_DATE
      OR (
        NULLIF(TRIM(COALESCE(b.booking_metadata->>'check_out_date', '')), '') IS NOT NULL
        AND (b.booking_metadata->>'check_out_date') ~ '^\d{4}-\d{2}-\d{2}$'
        AND (b.booking_metadata->>'check_out_date')::date > CURRENT_DATE
      )
    )
    AND b.status NOT IN ('cancelled', 'rejected', 'declined', 'no_show')
    AND NOT (b.status = 'holding' AND b.created_at < now() - interval '10 minutes');
$$;

REVOKE ALL ON FUNCTION public.get_booked_slots(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booked_slots(uuid) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_homestay_multinight_booked_slots_fix.sql >>>


-- >>> START: Ngam/supabase/migrations/20261216_security_booking_price_integrity_guard.sql <<<
-- ==============================================================================
-- SECURITY PATCH: BOOKING PRICE INTEGRITY GUARD (ANTI TAMPERING & NEGATIVE PRICE)
-- Tarikh : 2026-12-16
-- Fail   : 20261216_security_booking_price_integrity_guard.sql
-- ==============================================================================
-- Tujuan:
-- 1. Pastikan kolum `public.bookings.total_price` tidak boleh bernilai negatif (`>= 0`).
-- 2. Kemas kini trigger `guard_booking_payment_fields()` supaya pelanggan TIDAK boleh
--    mengubah `total_price` selepas sesi bayaran CHIP dimulakan (`chip_purchase_id` /
--    `expected_amount_cents` wujud) atau selepas `payment_status = 'paid'`.
-- Idempotent: selamat dijalankan berulang kali.

-- 1. Kekangan harga tidak negatif pada jadual bookings
DO $$
BEGIN
  ALTER TABLE public.bookings DROP CONSTRAINT IF EXISTS bookings_total_price_non_negative;
  ALTER TABLE public.bookings
    ADD CONSTRAINT bookings_total_price_non_negative CHECK (COALESCE(total_price, 0) >= 0);
EXCEPTION WHEN OTHERS THEN NULL;
END $$;

-- 2. Kemas kini trigger keselamatan tempahan untuk lindungi `total_price` daripada diubah pelanggan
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

  IF COALESCE(NEW.total_price, 0) < 0 THEN
    RAISE EXCEPTION 'Pelanggaran Integriti Kewangan: Jumlah harga tempahan tidak boleh negatif.';
  END IF;

  v_new_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);

  IF TG_OP = 'INSERT' THEN
    FOREACH k IN ARRAY ARRAY['paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
      v_new_meta := v_new_meta - k;
    END LOOP;
    IF LOWER(COALESCE(v_new_meta->>'payment_status', '')) = 'paid' THEN
      v_new_meta := jsonb_set(v_new_meta, '{payment_status}', '"pending"'::jsonb, true);
    END IF;
    NEW.booking_metadata := v_new_meta;
    RETURN NEW;
  END IF;

  v_old_meta := COALESCE(OLD.booking_metadata, '{}'::jsonb);

  -- Sekat perubahan `total_price` sebaik sahaja pembayaran dimulakan atau telah dibayar
  IF (
    v_old_meta ? 'chip_purchase_id'
    OR v_old_meta ? 'expected_amount_cents'
    OR LOWER(COALESCE(v_old_meta->>'payment_status', '')) = 'paid'
  ) AND NEW.total_price IS DISTINCT FROM OLD.total_price THEN
    NEW.total_price := OLD.total_price;
  END IF;

  FOREACH k IN ARRAY ARRAY['payment_status', 'paid_at', 'chip_purchase_id', 'expected_amount_cents'] LOOP
    IF v_old_meta ? k THEN
      v_new_meta := jsonb_set(v_new_meta, ARRAY[k], v_old_meta->k, true);
    ELSE
      v_new_meta := v_new_meta - k;
    END IF;
  END LOOP;
  NEW.booking_metadata := v_new_meta;

  NEW.business_id := OLD.business_id;
  NEW.customer_id := OLD.customer_id;

  IF NEW.status IS DISTINCT FROM OLD.status
     AND NEW.status NOT IN ('holding', 'pending', 'cancelled') THEN
    NEW.status := OLD.status;
  END IF;

  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_security_booking_price_integrity_guard.sql >>>


-- >>> START: Ngam/supabase/migrations/20261216_security_pdpa_privacy_lockdown.sql <<<
-- ==============================================================================
-- SECURITY PATCH: PDPA PRIVACY LOCKDOWN (USERS, LOYALTY CARDS, QUEUE TICKETS)
-- Tarikh : 2026-12-16
-- Fail   : 20261216_security_pdpa_privacy_lockdown.sql
-- ==============================================================================
-- Tujuan:
-- 1. public.users: Tutup bacaan terbuka (`USING (true)`) supaya pengguna biasa
--    TIDAK boleh tarik email, telefon, alamat, tarikh lahir, baki, atau token FCM
--    pengguna lain. Peniaga/staf hanya boleh baca pelanggan yang pernah berurusan
--    (order / booking / chat) dengan kedai mereka.
-- 2. RPC selamat `get_public_user_profiles(UUID[])` (hanya pulangkan id, nama, avatar)
--    dan `lookup_user_id_by_email(TEXT)` (hanya untuk pemilik kedai / super_admin
--    tambah staf, pulangkan UUID sahaja tanpa PII).
-- 3. public.customer_loyalty_cards: Tutup bacaan awam (`USING (true)`). Pelanggan
--    hanya boleh baca kad kesetiaan sendiri; peniaga/staf/admin kekal boleh urus
--    kad kedai mereka.
-- 4. public.queue_tickets: Halang `anon` daripada membaca `customer_name` /
--    `customer_phone` dan halang `anon` daripada spam INSERT tiket giliran.
-- Idempotent: selamat dijalankan berulang kali.

-- ------------------------------------------------------------------------------
-- 1. PUBLIC.USERS — Tutup bacaan terbuka (PDPA)
-- ------------------------------------------------------------------------------
DROP POLICY IF EXISTS "Users can be viewed by anyone" ON public.users;
DROP POLICY IF EXISTS "Users read own or business customers" ON public.users;

CREATE POLICY "Users read own or business customers"
  ON public.users FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.user_roles ur
      WHERE ur.user_id = auth.uid() AND ur.role = 'super_admin'
    )
    OR EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.customer_id = users.id
        AND (
          o.owner_user_id = auth.uid()
          OR EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = o.business_id AND b.owner_user_id = auth.uid())
          OR public.is_active_staff_of(o.business_id)
        )
    )
    OR EXISTS (
      SELECT 1 FROM public.bookings bk
      WHERE bk.customer_id = users.id
        AND (
          EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = bk.business_id AND b.owner_user_id = auth.uid())
          OR public.is_active_staff_of(bk.business_id)
        )
    )
    OR EXISTS (
      SELECT 1 FROM public.conversations c
      WHERE (c.user1_id = users.id AND c.user2_id = auth.uid())
         OR (c.user2_id = users.id AND c.user1_id = auth.uid())
         OR (
           c.business_id IS NOT NULL
           AND (c.user1_id = users.id OR c.user2_id = users.id)
           AND (
             EXISTS (SELECT 1 FROM public.businesses b WHERE b.id = c.business_id AND b.owner_user_id = auth.uid())
             OR public.is_active_staff_of(c.business_id)
           )
         )
    )
  );

-- RPC selamat untuk komen feed & paparan profil awam (TIADA email/telefon/alamat/baki)
CREATE OR REPLACE FUNCTION public.get_public_user_profiles(p_user_ids UUID[])
RETURNS TABLE (
  id UUID,
  user_name VARCHAR,
  user_avatar_url VARCHAR
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT u.id, u.user_name, u.user_avatar_url
  FROM public.users u
  WHERE u.id = ANY(COALESCE(p_user_ids, ARRAY[]::UUID[]));
$$;

REVOKE ALL ON FUNCTION public.get_public_user_profiles(UUID[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_user_profiles(UUID[]) TO anon, authenticated;

-- RPC selamat untuk pemilik kedai / super_admin cari UUID staf melalui email
-- (pulangkan UUID sahaja, tiada nama/telefon/alamat didedahkan)
CREATE OR REPLACE FUNCTION public.lookup_user_id_by_email(p_email TEXT)
RETURNS UUID
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_target UUID;
BEGIN
  IF v_uid IS NULL OR NULLIF(TRIM(COALESCE(p_email, '')), '') IS NULL THEN
    RETURN NULL;
  END IF;

  IF NOT (
    EXISTS (SELECT 1 FROM public.businesses b WHERE b.owner_user_id = v_uid)
    OR EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = v_uid AND ur.role = 'super_admin')
  ) THEN
    RETURN NULL;
  END IF;

  SELECT u.id INTO v_target
  FROM public.users u
  WHERE LOWER(u.user_email) = LOWER(TRIM(p_email))
  LIMIT 1;

  RETURN v_target;
END;
$$;

REVOKE ALL ON FUNCTION public.lookup_user_id_by_email(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lookup_user_id_by_email(TEXT) TO authenticated;

-- ------------------------------------------------------------------------------
-- 2. PUBLIC.CUSTOMER_LOYALTY_CARDS — Tutup bacaan awam (nama & telefon pelanggan)
-- ------------------------------------------------------------------------------
ALTER TABLE public.customer_loyalty_cards
  ADD COLUMN IF NOT EXISTS user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL;

DROP POLICY IF EXISTS "Customer loyalty cards public read" ON public.customer_loyalty_cards;
DROP POLICY IF EXISTS "Customers read own loyalty cards" ON public.customer_loyalty_cards;
CREATE POLICY "Customers read own loyalty cards"
  ON public.customer_loyalty_cards FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
  );

DROP POLICY IF EXISTS "Customers join loyalty program" ON public.customer_loyalty_cards;
CREATE POLICY "Customers join loyalty program"
  ON public.customer_loyalty_cards FOR INSERT TO authenticated
  WITH CHECK (
    (user_id = auth.uid() OR user_id IS NULL)
    AND COALESCE(current_stamps, 0) = 0
    AND COALESCE(total_rewards_redeemed, 0) = 0
  );

REVOKE SELECT ON public.customer_loyalty_cards FROM anon;

-- ------------------------------------------------------------------------------
-- 3. PUBLIC.QUEUE_TICKETS — Lindungi nama/telefon daripada anon & sekat spam INSERT
-- ------------------------------------------------------------------------------
REVOKE SELECT ON public.queue_tickets FROM anon;
GRANT SELECT (id, business_id, ticket_number, status, created_at) ON public.queue_tickets TO anon;

DROP POLICY IF EXISTS "Queue tickets public insert" ON public.queue_tickets;
DROP POLICY IF EXISTS "Queue tickets authenticated insert" ON public.queue_tickets;
CREATE POLICY "Queue tickets authenticated insert"
  ON public.queue_tickets FOR INSERT TO authenticated
  WITH CHECK (
    status IN ('waiting', 'pending')
  );

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261216_security_pdpa_privacy_lockdown.sql >>>


-- >>> START: Ngam/supabase/migrations/20261217_booking_public_share_ticket.sql <<<
-- ==============================================================================
-- BOOKING: PUBLIC SHAREABLE TICKET LINK (TOKEN-BASED, PRIVACY-SAFE)
-- Tarikh : 2026-12-17
-- Fail   : 20261217_booking_public_share_ticket.sql
-- ==============================================================================
-- Tujuan:
-- 1. Menjana `booking_metadata->>'share_token'` rawak 24-aksara (96-bit entropy)
--    secara automatik bagi setiap tempahan baharu + backfill tempahan sedia ada.
-- 2. Menyediakan RPC SECURITY DEFINER `get_booking_ticket_by_token(p_token)` yang
--    boleh dibuka oleh sesiapa yang menerima link `https://ngam.dev/t/<token>`
--    TANPA perlu log masuk (sesuai untuk dikongsi ke ahli keluarga / tetamu),
--    tetapi HANYA memulangkan maklumat selamat (TIDAK mendedahkan telefon/emel
--    pelanggan, PIN lockbox, kata laluan Wi-Fi, atau butiran pembayaran sensitif).
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- 1. Trigger function: auto-assign unguessable share_token on INSERT
CREATE OR REPLACE FUNCTION public.trg_fn_bookings_assign_share_token()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_meta jsonb;
  v_token text;
BEGIN
  v_meta := COALESCE(NEW.booking_metadata, '{}'::jsonb);
  v_token := NULLIF(TRIM(COALESCE(v_meta->>'share_token', '')), '');

  IF v_token IS NULL THEN
    v_token := encode(gen_random_bytes(12), 'hex');
    NEW.booking_metadata := v_meta || jsonb_build_object('share_token', v_token);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_bookings_assign_share_token ON public.bookings;
CREATE TRIGGER trg_bookings_assign_share_token
  BEFORE INSERT ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fn_bookings_assign_share_token();

-- 2. Backfill existing bookings that do not yet have a share_token
UPDATE public.bookings
SET booking_metadata = COALESCE(booking_metadata, '{}'::jsonb)
  || jsonb_build_object('share_token', encode(gen_random_bytes(12), 'hex'))
WHERE COALESCE(TRIM(booking_metadata->>'share_token'), '') = '';

-- 3. Index for fast O(1) lookup by share_token
CREATE INDEX IF NOT EXISTS idx_bookings_share_token
  ON public.bookings ((booking_metadata->>'share_token'))
  WHERE COALESCE(booking_metadata->>'share_token', '') <> '';

-- 4. Privacy-safe public ticket RPC (callable by anon & authenticated)
CREATE OR REPLACE FUNCTION public.get_booking_ticket_by_token(p_token text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clean_token text;
  v_row record;
  v_meta jsonb;
  v_first_name text;
  v_address text;
  v_short_ref text;
  v_is_owner boolean := false;
BEGIN
  v_clean_token := NULLIF(TRIM(COALESCE(p_token, '')), '');
  IF v_clean_token IS NULL OR length(v_clean_token) < 12 THEN
    RETURN NULL;
  END IF;

  SELECT
    b.id,
    b.business_id,
    b.customer_id,
    b.customer_name,
    b.service_name,
    b.booking_date,
    b.booking_time,
    b.status,
    b.total_price,
    b.pax,
    b.booking_metadata,
    b.created_at,
    biz.business_name,
    biz.business_industry,
    biz.business_logo_url,
    biz.address_line,
    biz.postcode,
    biz.business_city,
    biz.state,
    biz.business_phone,
    biz.latitude,
    biz.longitude
  INTO v_row
  FROM public.bookings b
  JOIN public.businesses biz ON biz.id = b.business_id
  WHERE b.booking_metadata->>'share_token' = v_clean_token
  LIMIT 1;

  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  v_meta := COALESCE(v_row.booking_metadata, '{}'::jsonb);

  -- Privacy: hanya pulangkan nama pertama sahaja
  v_first_name := split_part(TRIM(COALESCE(v_row.customer_name, 'Tetamu')), ' ', 1);
  IF v_first_name = '' THEN
    v_first_name := 'Tetamu';
  END IF;

  -- Bina alamat penuh premis
  v_address := TRIM(BOTH ', ' FROM concat_ws(', ',
    NULLIF(TRIM(COALESCE(v_row.address_line, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.postcode, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.business_city, '')), ''),
    NULLIF(TRIM(COALESCE(v_row.state, '')), '')
  ));

  -- Rujukan pendek
  v_short_ref := COALESCE(
    NULLIF(TRIM(COALESCE(v_meta->>'short_ref', '')), ''),
    NULLIF(TRIM(COALESCE(v_meta->>'booking_id', '')), ''),
    'NB' || UPPER(LEFT(REPLACE(v_row.id::text, '-', ''), 8))
  );

  -- Semak sama ada pengguna yang sedang log masuk ialah pemilik tempahan ini
  IF auth.uid() IS NOT NULL THEN
    IF v_row.customer_id = auth.uid()
       OR NULLIF(TRIM(COALESCE(v_meta->>'customer_auth_id', '')), '') = auth.uid()::text THEN
      v_is_owner := true;
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'booking_id', v_row.id,
    'short_ref', v_short_ref,
    'status', v_row.status,
    'payment_status', NULLIF(TRIM(COALESCE(v_meta->>'payment_status', '')), ''),
    'service_name', v_row.service_name,
    'room_name', NULLIF(TRIM(COALESCE(v_meta->>'room_name', '')), ''),
    'booking_date', v_row.booking_date,
    'booking_time', v_row.booking_time,
    'check_in_date', NULLIF(TRIM(COALESCE(v_meta->>'check_in_date', '')), ''),
    'check_out_date', NULLIF(TRIM(COALESCE(v_meta->>'check_out_date', '')), ''),
    'nights_count', CASE
      WHEN (v_meta->>'nights_count') ~ '^\d+$' THEN (v_meta->>'nights_count')::int
      ELSE NULL
    END,
    'pax', COALESCE(v_row.pax, 1),
    'total_price', COALESCE(v_row.total_price, 0),
    'guest_first_name', v_first_name,
    'business_id', v_row.business_id,
    'business_name', v_row.business_name,
    'business_industry', v_row.business_industry,
    'business_logo_url', v_row.business_logo_url,
    'business_address', v_address,
    'business_phone', v_row.business_phone,
    'business_latitude', v_row.latitude,
    'business_longitude', v_row.longitude,
    'is_owner', v_is_owner
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_booking_ticket_by_token(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_booking_ticket_by_token(text) TO anon, authenticated;
-- <<< END: Ngam/supabase/migrations/20261217_booking_public_share_ticket.sql >>>


-- >>> START: Ngam/supabase/migrations/20261217_security_atomic_voucher_redemption.sql <<<
-- ==============================================================================
-- SECURITY PATCH: ATOMIC VOUCHER QUOTA ENFORCEMENT & ANTI OVER-REDEMPTION
-- Tarikh : 2026-12-17
-- Fail   : 20261217_security_atomic_voucher_redemption.sql
-- ==============================================================================
-- Tujuan:
-- 1. Menguatkuasakan kuota baucar (`total_usage_limit` & `usage_limit_per_user`)
--    dan menaikkan `times_used` secara ATOMIK (`FOR UPDATE`) di peringkat pelayan
--    apabila rekod dimasukkan ke `public.voucher_usages`.
-- 2. Memastikan pelanggan biasa TIDAK boleh memalsukan / mengubah `public.vouchers`
--    atau memadam rekod `public.voucher_usages`.
-- Idempotent: selamat dijalankan berulang kali.

CREATE OR REPLACE FUNCTION public.enforce_voucher_quota_and_increment()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_voucher RECORD;
  v_user_uses INT := 0;
BEGIN
  IF NEW.voucher_id IS NULL THEN
    RETURN NEW;
  END IF;

  -- Kunci baris baucar secara atomik supaya tiada race-condition penebusan serentak
  SELECT *
  INTO v_voucher
  FROM public.vouchers
  WHERE id = NEW.voucher_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Baucar tidak wujud.';
  END IF;

  IF v_voucher.is_active IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'Baucar ini telah dinyahaktifkan.';
  END IF;

  IF v_voucher.start_date IS NOT NULL AND v_voucher.start_date > NOW() THEN
    RAISE EXCEPTION 'Tempoh promosi baucar ini belum bermula.';
  END IF;

  IF v_voucher.end_date IS NOT NULL AND v_voucher.end_date < NOW() THEN
    RAISE EXCEPTION 'Baucar ini telah tamat tempoh.';
  END IF;

  IF COALESCE(v_voucher.total_usage_limit, 0) > 0
     AND COALESCE(v_voucher.times_used, 0) >= v_voucher.total_usage_limit THEN
    RAISE EXCEPTION 'Kuota keseluruhan baucar ini telah habis.';
  END IF;

  IF COALESCE(v_voucher.usage_limit_per_user, 0) > 0
     AND (NEW.user_id IS NOT NULL OR NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL) THEN
    SELECT COUNT(*)
    INTO v_user_uses
    FROM public.voucher_usages vu
    WHERE vu.voucher_id = NEW.voucher_id
      AND (
        (NEW.user_id IS NOT NULL AND vu.user_id = NEW.user_id)
        OR (
          NULLIF(TRIM(COALESCE(NEW.customer_phone, '')), '') IS NOT NULL
          AND vu.customer_phone = TRIM(NEW.customer_phone)
        )
      );

    IF v_user_uses >= v_voucher.usage_limit_per_user THEN
      RAISE EXCEPTION 'Anda telah mencapai had penebusan untuk baucar ini.';
    END IF;
  END IF;

  -- Naikkan times_used secara atomik di pelayan
  UPDATE public.vouchers
  SET times_used = COALESCE(times_used, 0) + 1
  WHERE id = NEW.voucher_id;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_enforce_voucher_quota_and_increment ON public.voucher_usages;
CREATE TRIGGER trg_enforce_voucher_quota_and_increment
  BEFORE INSERT ON public.voucher_usages
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_voucher_quota_and_increment();

-- Sekat pelanggan daripada memadam atau mengubah sejarah penebusan baucar
REVOKE UPDATE, DELETE, TRUNCATE ON public.voucher_usages FROM anon, authenticated;

NOTIFY pgrst, 'reload schema';
-- <<< END: Ngam/supabase/migrations/20261217_security_atomic_voucher_redemption.sql >>>


-- ==============================================================================
-- GAP-FILL PATCH: MISSING TABLES, COLUMNS & RPCS VERIFIED FROM FLUTTER CODEBASE
-- ==============================================================================

-- 1. Missing columns on existing tables (queried by Ngam / Ngam_Business / Ngam_Admin)
ALTER TABLE public.businesses
  ADD COLUMN IF NOT EXISTS trading_name TEXT,
  ADD COLUMN IF NOT EXISTS address TEXT,
  ADD COLUMN IF NOT EXISTS is_open BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS rating NUMERIC(3, 2) NOT NULL DEFAULT 0.00,
  ADD COLUMN IF NOT EXISTS total_reviews INT NOT NULL DEFAULT 0;

ALTER TABLE public.billing_invoices
  ADD COLUMN IF NOT EXISTS transaction_volume INT DEFAULT 0,
  ADD COLUMN IF NOT EXISTS gateway_id TEXT;

DO $$ BEGIN
  ALTER TABLE public.billing_invoices
    DROP CONSTRAINT IF EXISTS billing_invoices_business_month_key;
  ALTER TABLE public.billing_invoices
    ADD CONSTRAINT billing_invoices_business_month_key UNIQUE (business_id, billing_month);
EXCEPTION WHEN OTHERS THEN NULL; END $$;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS fulfillment_type TEXT;

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS fcm_token TEXT;

ALTER TABLE public.loyalty_programs
  ADD COLUMN IF NOT EXISTS stamps_required INT NOT NULL DEFAULT 5,
  ADD COLUMN IF NOT EXISTS reward_description TEXT;

DO $$ BEGIN
  ALTER TABLE public.customer_loyalty_cards
    ALTER COLUMN program_id DROP NOT NULL;
EXCEPTION WHEN OTHERS THEN NULL; END $$;

-- 2. Reviews table (used by Stay Discovery, Store Reviews, Product Detail & Order Tracker)
CREATE TABLE IF NOT EXISTS public.reviews (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id     UUID NOT NULL REFERENCES public.businesses(id) ON DELETE CASCADE,
  user_id         UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  rating          INT NOT NULL CHECK (rating >= 1 AND rating <= 5),
  comment         TEXT DEFAULT '',
  images          JSONB DEFAULT '[]'::jsonb,
  image_urls      JSONB DEFAULT '[]'::jsonb,
  service_name    TEXT DEFAULT '',
  variant_name    TEXT DEFAULT '',
  reviewer_name   TEXT DEFAULT '',
  reviewer_avatar TEXT DEFAULT '',
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_reviews_business_id ON public.reviews (business_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reviews_user_id ON public.reviews (user_id);

ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Public can read reviews" ON public.reviews;
CREATE POLICY "Public can read reviews"
  ON public.reviews FOR SELECT
  USING (true);

DROP POLICY IF EXISTS "Users can create own reviews" ON public.reviews;
CREATE POLICY "Users can create own reviews"
  ON public.reviews FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can update own reviews" ON public.reviews;
CREATE POLICY "Users can update own reviews"
  ON public.reviews FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS "Users can delete own reviews" ON public.reviews;
CREATE POLICY "Users can delete own reviews"
  ON public.reviews FOR DELETE TO authenticated
  USING (user_id = auth.uid());

-- 3. User Addresses table (used as fallback phone/address book in Bookings)
CREATE TABLE IF NOT EXISTS public.user_addresses (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  label          TEXT DEFAULT 'Rumah',
  recipient_name TEXT DEFAULT '',
  phone          TEXT DEFAULT '',
  address_line   TEXT DEFAULT '',
  postcode       TEXT DEFAULT '',
  city           TEXT DEFAULT '',
  state          TEXT DEFAULT '',
  is_default     BOOLEAN NOT NULL DEFAULT false,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_user_addresses_user_id ON public.user_addresses (user_id);

ALTER TABLE public.user_addresses ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users manage own addresses" ON public.user_addresses;
CREATE POLICY "Users manage own addresses"
  ON public.user_addresses FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- 4. RPC: get_ready_business_ids() — used on Ngam Home screen for fast catalog readiness
CREATE OR REPLACE FUNCTION public.get_ready_business_ids()
RETURNS TABLE (business_id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT DISTINCT b.id AS business_id
  FROM public.businesses b
  WHERE b.status = 'active'
    AND (
      EXISTS (
        SELECT 1 FROM public.business_products bp
        WHERE bp.shop_id = b.id AND COALESCE(bp.is_active, true) = true
      )
      OR EXISTS (
        SELECT 1 FROM public.business_settings bs
        WHERE bs.business_id = b.id
          AND (
            jsonb_array_length(COALESCE(bs.operating_hours->'rooms', '[]'::jsonb)) > 0
            OR jsonb_array_length(COALESCE(bs.operating_hours->'courts', '[]'::jsonb)) > 0
            OR jsonb_array_length(COALESCE(bs.operating_hours->'services', '[]'::jsonb)) > 0
          )
      )
    );
$$;

REVOKE ALL ON FUNCTION public.get_ready_business_ids() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_ready_business_ids() TO anon, authenticated;

-- 5. RPC: join_store_membership(p_business_id) — safe 1-click membership join (PDPA-compliant)
CREATE OR REPLACE FUNCTION public.join_store_membership(p_business_id UUID)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_existing_id UUID;
  v_program_id UUID;
  v_stamps_req INT := 5;
  v_name TEXT := 'Pelanggan Ngam';
  v_phone TEXT := '';
  v_new_id UUID;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT id INTO v_existing_id
  FROM public.customer_loyalty_cards
  WHERE business_id = p_business_id AND user_id = v_uid
  LIMIT 1;

  IF v_existing_id IS NOT NULL THEN
    RETURN v_existing_id;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(user_name), ''), 'Pelanggan Ngam'),
         COALESCE(TRIM(user_phone), '')
  INTO v_name, v_phone
  FROM public.users
  WHERE id = v_uid
  LIMIT 1;

  SELECT id, COALESCE(stamps_required, 5)
  INTO v_program_id, v_stamps_req
  FROM public.loyalty_programs
  WHERE business_id = p_business_id
  LIMIT 1;

  INSERT INTO public.customer_loyalty_cards (
    program_id, business_id, user_id, customer_name, customer_phone,
    current_stamps, total_stamps_required
  ) VALUES (
    v_program_id, p_business_id, v_uid, COALESCE(v_name, 'Pelanggan Ngam'), COALESCE(v_phone, ''),
    0, COALESCE(v_stamps_req, 5)
  )
  RETURNING id INTO v_new_id;

  RETURN v_new_id;
END;
$$;

REVOKE ALL ON FUNCTION public.join_store_membership(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.join_store_membership(UUID) TO authenticated;
