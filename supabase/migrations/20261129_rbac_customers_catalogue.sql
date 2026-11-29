-- Restrict writes on customers and products_services to owner, accountant, or admin roles
CREATE OR REPLACE FUNCTION public.can_manage_master_data(target_org_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.organization_members m
    WHERE m.org_id = target_org_id
      AND m.user_id = auth.uid()
      AND lower(coalesce(m.role, '')) IN ('owner', 'accountant', 'admin')
  );
$$;

-- Customers policies
DROP POLICY IF EXISTS "customers_write_master_roles" ON public.customers;
DROP POLICY IF EXISTS "customers_insert_org" ON public.customers;
DROP POLICY IF EXISTS "customers_update_org" ON public.customers;
DROP POLICY IF EXISTS "customers_delete_org" ON public.customers;

CREATE POLICY "customers_insert_master_roles"
  ON public.customers FOR INSERT
  WITH CHECK (public.can_manage_master_data(org_id));

CREATE POLICY "customers_update_master_roles"
  ON public.customers FOR UPDATE
  USING (public.can_manage_master_data(org_id))
  WITH CHECK (public.can_manage_master_data(org_id));

CREATE POLICY "customers_delete_master_roles"
  ON public.customers FOR DELETE
  USING (public.can_manage_master_data(org_id));

-- Products & Services policies
DROP POLICY IF EXISTS "products_services_write_master_roles" ON public.products_services;
DROP POLICY IF EXISTS "products_services_insert_org" ON public.products_services;
DROP POLICY IF EXISTS "products_services_update_org" ON public.products_services;
DROP POLICY IF EXISTS "products_services_delete_org" ON public.products_services;

CREATE POLICY "products_services_insert_master_roles"
  ON public.products_services FOR INSERT
  WITH CHECK (public.can_manage_master_data(org_id));

CREATE POLICY "products_services_update_master_roles"
  ON public.products_services FOR UPDATE
  USING (public.can_manage_master_data(org_id))
  WITH CHECK (public.can_manage_master_data(org_id));

CREATE POLICY "products_services_delete_master_roles"
  ON public.products_services FOR DELETE
  USING (public.can_manage_master_data(org_id));