-- Driver KYC and PSV compliance fields
alter table public.drivers
  add column if not exists national_id_no text,
  add column if not exists dl_classes text,
  add column if not exists psv_badge_no text,
  add column if not exists psv_badge_expiry date,
  add column if not exists good_conduct_ref text,
  add column if not exists good_conduct_expiry date,
  add column if not exists kra_pin text,
  add column if not exists emergency_contact_name text,
  add column if not exists emergency_contact_phone text,
  add column if not exists kyc_verified boolean not null default false,
  add column if not exists compliance_notes text;
