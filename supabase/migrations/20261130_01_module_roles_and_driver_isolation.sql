-- Link a driver profile to the authenticated team account used for row-level access.
alter table public.drivers
  add column if not exists user_id uuid references auth.users(id) on delete set null;

create unique index if not exists drivers_org_user_id_unique
  on public.drivers (org_id, user_id)
  where user_id is not null;

create or replace function public.current_org_role(p_org_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select lower(trim(coalesce(m.role, '')))
  from public.organization_members m
  where m.org_id = p_org_id
    and m.user_id = auth.uid()
  limit 1;
$$;

create or replace function public.is_org_driver_user(p_org_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.organization_members m
    where m.org_id = p_org_id
      and m.user_id = p_user_id
      and lower(trim(m.role)) = 'driver'
      and (
        p_user_id = auth.uid()
        or public.current_org_role(p_org_id) in ('owner', 'admin', 'accountant')
      )
  );
$$;

create or replace function public.is_assigned_trip_driver(p_org_id uuid, p_trip_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.trips t
    join public.drivers d on d.org_id = t.org_id and d.id = t.driver_id
    where t.org_id = p_org_id
      and t.id = p_trip_id
      and d.user_id = auth.uid()
      and d.status = 'ACTIVE'
  );
$$;

create or replace function public.is_assigned_vehicle_driver(p_org_id uuid, p_vehicle_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.trips t
    join public.drivers d on d.org_id = t.org_id and d.id = t.driver_id
    where t.org_id = p_org_id
      and t.vehicle_id = p_vehicle_id
      and d.user_id = auth.uid()
      and d.status = 'ACTIVE'
  );
$$;

create or replace function public.can_manage_transport(p_org_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.current_org_role(p_org_id) not in ('driver', 'caretaker', 'viewer');
$$;

revoke all on function public.current_org_role(uuid) from public;
revoke all on function public.is_org_driver_user(uuid, uuid) from public;
revoke all on function public.is_assigned_trip_driver(uuid, uuid) from public;
revoke all on function public.is_assigned_vehicle_driver(uuid, uuid) from public;
revoke all on function public.can_manage_transport(uuid) from public;
grant execute on function public.current_org_role(uuid) to authenticated;
grant execute on function public.is_org_driver_user(uuid, uuid) to authenticated;
grant execute on function public.is_assigned_trip_driver(uuid, uuid) to authenticated;
grant execute on function public.is_assigned_vehicle_driver(uuid, uuid) to authenticated;
grant execute on function public.can_manage_transport(uuid) to authenticated;

-- Keep database authorization aligned with the client role capabilities.
create or replace function public.has_capability(p_org_id uuid, p_capability text)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_sub public.subscriptions%rowtype;
  v_role text;
  v_rank int;
  v_modules text[];
  v_entitled boolean := false;
  v_enabled boolean := false;
  v_override jsonb;
  v_is_non_stock_only boolean;
begin
  if not public.is_org_member(p_org_id) then
    return false;
  end if;

  select * into v_sub from public.subscriptions where org_id = p_org_id;
  select lower(trim(coalesce(role, 'member'))) into v_role
  from public.organization_members
  where org_id = p_org_id and user_id = auth.uid();

  v_rank := case upper(coalesce(v_sub.plan, 'STARTER'))
    when 'STARTER' then 1
    when 'ESSENTIAL' then 2
    when 'GROWTH' then 3
    when 'INTELLIGENCE' then 4
    when 'ENTERPRISE' then 5
    else 1
  end;

  v_modules := coalesce(v_sub.enabled_modules, array[]::text[]);
  if coalesce(v_sub.transport_addon, false) and not ('TRANSPORT' = any(v_modules)) then
    v_modules := array_append(v_modules, 'TRANSPORT');
  end if;

  v_entitled := case p_capability
    when 'core.customers' then true
    when 'core.customers_manage' then true
    when 'core.catalogue' then true
    when 'core.catalogue_manage' then true
    when 'core.sales_documents' then true
    when 'core.expenses' then true
    when 'core.basic_reports' then true
    when 'core.attachments' then v_rank >= 2
    when 'core.branding_templates' then v_rank >= 2
    when 'core.gl_statements' then v_rank >= 2
    when 'core.exports' then v_rank >= 2
    when 'core.team_roles' then v_rank >= 3
    when 'core.suppliers_ap' then v_rank >= 3
    when 'inventory.stock_control' then v_rank >= 3
    when 'intelligence.bi' then v_rank >= 4
    when 'intelligence.targets' then v_rank >= 4
    when 'intelligence.tax_profiles' then v_rank >= 4
    when 'enterprise.multi_branch' then v_rank >= 5
    when 'enterprise.approvals' then v_rank >= 5
    when 'transport.enquiries_bookings' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'transport.vehicles' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'transport.drivers' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'transport.trips' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'transport.fuel_maintenance' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'transport.trip_profitability' then 'TRANSPORT' = any(v_modules) and v_rank >= 1
    when 'rentals.properties' then 'RENTALS' = any(v_modules) and v_rank >= 1
    when 'rentals.tenancies' then 'RENTALS' = any(v_modules) and v_rank >= 1
    when 'rentals.billing' then 'RENTALS' = any(v_modules) and v_rank >= 1
    when 'rentals.payments' then 'RENTALS' = any(v_modules) and v_rank >= 1
    when 'rentals.caretakers' then 'RENTALS' = any(v_modules) and v_rank >= 1
    when 'rentals.owners_remittances' then 'RENTALS' = any(v_modules) and v_rank >= 3
    when 'warehouse.operations' then 'WAREHOUSE' = any(v_modules) and v_rank >= 3
    when 'procurement.advanced' then 'PROCUREMENT' = any(v_modules) and v_rank >= 3
    when 'manufacturing.operations' then 'MANUFACTURING' = any(v_modules) and v_rank >= 3
    when 'payroll.operations' then 'PAYROLL' = any(v_modules) and v_rank >= 1
    when 'crm.pipeline' then 'CRM' = any(v_modules) and v_rank >= 1
    else false
  end;

  if not v_entitled then
    return false;
  end if;

  v_enabled := true;
  v_is_non_stock_only :=
    ('TRANSPORT' = any(v_modules) or 'RENTALS' = any(v_modules) or 'PAYROLL' = any(v_modules) or 'CRM' = any(v_modules))
    and not ('WAREHOUSE' = any(v_modules))
    and not ('MANUFACTURING' = any(v_modules));

  if p_capability = 'inventory.stock_control' and v_is_non_stock_only then
    v_enabled := false;
  end if;

  v_override := coalesce(v_sub.capability_overrides, '{}'::jsonb) -> p_capability;
  if v_override is not null then
    if v_override = 'true'::jsonb then v_enabled := true;
    elsif v_override = 'false'::jsonb then v_enabled := false;
    end if;
  end if;

  if not v_enabled then
    return false;
  end if;

  if v_role in ('owner', 'admin') then
    return true;
  end if;
  if p_capability in ('core.team_roles', 'enterprise.approvals') then
    return false;
  end if;
  if p_capability in ('core.customers_manage', 'core.catalogue_manage') then
    return v_role = 'accountant';
  end if;
  if v_role = 'driver' then
    return p_capability in ('core.attachments', 'transport.trips', 'transport.fuel_maintenance');
  end if;
  if v_role = 'caretaker' then
    return p_capability in (
      'core.customers',
      'core.expenses',
      'core.attachments',
      'rentals.properties',
      'rentals.tenancies',
      'rentals.billing'
    );
  end if;

  return true;
end;
$$;

revoke all on function public.has_capability(uuid, text) from public;
grant execute on function public.has_capability(uuid, text) to authenticated;

-- Drivers can read only their own driver record and assigned vehicle/trip/cost rows.
drop policy if exists "drivers_select_transport" on public.drivers;
create policy "drivers_select_transport"
  on public.drivers for select to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_transport_addon(org_id)
    and (
      public.current_org_role(org_id) <> 'driver'
      or user_id = auth.uid()
    )
  );

drop policy if exists "drivers_write_transport" on public.drivers;
create policy "drivers_insert_transport" on public.drivers
  for insert to authenticated
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
    and (user_id is null or public.is_org_driver_user(org_id, user_id))
  );
create policy "drivers_update_transport" on public.drivers
  for update to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  )
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
    and (user_id is null or public.is_org_driver_user(org_id, user_id))
  );
create policy "drivers_delete_transport" on public.drivers
  for delete to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );

drop policy if exists "vehicles_select_transport" on public.vehicles;
create policy "vehicles_select_transport"
  on public.vehicles for select to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_transport_addon(org_id)
    and (
      public.current_org_role(org_id) <> 'driver'
      or public.is_assigned_vehicle_driver(org_id, id)
    )
  );

drop policy if exists "vehicles_write_transport" on public.vehicles;
create policy "vehicles_insert_transport" on public.vehicles
  for insert to authenticated
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "vehicles_update_transport" on public.vehicles
  for update to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  )
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "vehicles_delete_transport" on public.vehicles
  for delete to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );

drop policy if exists "trips_select_transport" on public.trips;
create policy "trips_select_transport"
  on public.trips for select to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_transport_addon(org_id)
    and (
      public.current_org_role(org_id) <> 'driver'
      or public.is_assigned_trip_driver(org_id, id)
    )
  );

drop policy if exists "trips_write_transport" on public.trips;
create policy "trips_insert_transport" on public.trips
  for insert to authenticated
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "trips_update_transport" on public.trips
  for update to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  )
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "trips_delete_transport" on public.trips
  for delete to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );

drop policy if exists "vehicle_costs_select_transport" on public.vehicle_costs;
create policy "vehicle_costs_select_transport"
  on public.vehicle_costs for select to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_transport_addon(org_id)
    and (
      public.current_org_role(org_id) <> 'driver'
      or (trip_id is not null and public.is_assigned_trip_driver(org_id, trip_id))
    )
  );

drop policy if exists "vehicle_costs_write_transport" on public.vehicle_costs;
create policy "vehicle_costs_insert_transport_manager" on public.vehicle_costs
  for insert to authenticated
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "vehicle_costs_insert_transport_driver" on public.vehicle_costs
  for insert to authenticated
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.current_org_role(org_id) = 'driver'
    and cost_type in ('FUEL', 'OTHER')
    and trip_id is not null
    and public.is_assigned_trip_driver(org_id, trip_id)
    and (
      vehicle_id is null
      or exists (
        select 1
        from public.trips t
        where t.org_id = vehicle_costs.org_id
          and t.id = vehicle_costs.trip_id
          and t.vehicle_id = vehicle_costs.vehicle_id
      )
    )
  );
create policy "vehicle_costs_update_transport" on public.vehicle_costs
  for update to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  )
  with check (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );
create policy "vehicle_costs_delete_transport" on public.vehicle_costs
  for delete to authenticated
  using (
    public.is_org_member(org_id)
    and public.has_active_subscription(org_id)
    and public.has_transport_addon(org_id)
    and public.can_manage_transport(org_id)
  );

notify pgrst, 'reload schema';
