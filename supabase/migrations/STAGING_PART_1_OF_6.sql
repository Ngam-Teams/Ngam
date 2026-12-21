-- ==============================================================================
-- HOTFIX: STAGING BOOTSTRAP PART 1/6
-- Tarikh : 2026-12-21
-- Fail   : STAGING_PART_1_OF_6.sql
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

