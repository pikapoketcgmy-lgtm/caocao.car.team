-- What APAD's e-hailing licence conditions ask of the app (Keperluan Tahap Perkhidmatan, in force 1 February 2024).
-- NOT applied until the owner says so. Safe to run twice. Apply this BEFORE publishing the website that goes with it.
-- Nothing here changes how the app works today by itself: the two strict rules (need_papers, need_id) start switched off.
begin;

-- ---------- people: consent, identity proof (passengers), a chosen emergency contact ----------
alter table public.profiles add column if not exists consent_at  timestamptz;
alter table public.profiles add column if not exists consent_ver text;
alter table public.profiles add column if not exists id_status   text not null default 'none';
alter table public.profiles add column if not exists id_note     text;
alter table public.profiles add column if not exists sos_name    text;
alter table public.profiles add column if not exists sos_phone   text;
alter table public.profiles drop constraint if exists profiles_id_status_check;
alter table public.profiles add  constraint profiles_id_status_check check (id_status in ('none', 'pending', 'ok', 'rejected'));
alter table public.profiles drop constraint if exists profiles_sos_check;
alter table public.profiles add  constraint profiles_sos_check
  check ((sos_name is null or char_length(sos_name) <= 60) and (sos_phone is null or sos_phone ~ '^\+?[0-9]{7,16}$'));
-- a person may change their own emergency contact; consent and the identity check are written by the functions below only
grant update (sos_name, sos_phone) on public.profiles to authenticated;

-- ---------- drivers: numbers and end dates of the papers the company has checked ----------
alter table public.drivers add column if not exists evp_no      text;
alter table public.drivers add column if not exists evp_expires date;
alter table public.drivers add column if not exists psv_expires date;
alter table public.drivers add column if not exists ins_expires date;

alter table public.driver_docs add column if not exists checked_at timestamptz;
alter table public.driver_docs add column if not exists note       text;
alter table public.driver_docs drop constraint if exists driver_docs_kind_check;
alter table public.driver_docs add  constraint driver_docs_kind_check
  check (kind in ('ic', 'licence', 'car', 'psv', 'voc', 'insurance', 'evp'));

-- the vehicle permit (EVP) a ride was driven under, kept with the ride for its receipt
alter table public.rides add column if not exists driver_evp text;

-- ---------- switches and limits ----------
alter table public.fares add column if not exists need_papers boolean not null default false;
alter table public.fares add column if not exists need_id     boolean not null default false;
-- commission at most 20% for private cars; a peak price at most 2 times the usual fare
alter table public.fares drop constraint if exists fares_commission_cap;
alter table public.fares add  constraint fares_commission_cap check (company_percent <= 20);
alter table public.fares drop constraint if exists fares_peak_cap;
alter table public.fares add  constraint fares_peak_cap check (peak_times <= 2);

-- ---------- complaints, feedback and questions ----------
create table if not exists public.support_msgs (
  id         bigint generated always as identity primary key,
  user_id    uuid references public.profiles(id) on delete set null,
  ride_id    uuid references public.rides(id) on delete set null,
  kind       text not null check (kind in ('complaint', 'feedback', 'question')),
  body       text not null check (char_length(body) between 1 and 2000),
  created_at timestamptz not null default now(),
  reply      text check (char_length(reply) <= 2000),
  replied_at timestamptz,
  replied_by uuid
);
create index if not exists support_msgs_user on public.support_msgs (user_id, created_at desc);
create index if not exists support_msgs_open on public.support_msgs (created_at) where replied_at is null;
alter table public.support_msgs enable row level security;
drop policy if exists "support: own or admin" on public.support_msgs;
create policy "support: own or admin" on public.support_msgs for select to authenticated using (user_id = auth.uid() or public.is_admin());
revoke all on public.support_msgs from anon, authenticated;
grant select on public.support_msgs to authenticated;

-- ---------- notices to drivers (a promotion or a commission change must be told at least 3 days ahead) ----------
create table if not exists public.driver_notices (
  id         bigint generated always as identity primary key,
  title      text not null check (char_length(title) between 1 and 120),
  body       text not null check (char_length(body) between 1 and 1000),
  starts_on  date,
  created_at timestamptz not null default now(),
  created_by uuid
);
alter table public.driver_notices enable row level security;
drop policy if exists "notices: drivers and admins" on public.driver_notices;
create policy "notices: drivers and admins" on public.driver_notices for select to authenticated
  using (public.is_admin() or exists (select 1 from public.drivers d where d.id = auth.uid()));
revoke all on public.driver_notices from anon, authenticated;
grant select on public.driver_notices to authenticated;

-- ---------- consent ----------
create or replace function public.give_consent(p_ver text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  update public.profiles set consent_at = now(), consent_ver = left(coalesce(p_ver, ''), 20) where id = auth.uid();
end $$;

create or replace function public.profile_consent() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v text;
begin
  -- the box ticked on the sign-up form travels with the new account
  select left(nullif(trim(u.raw_user_meta_data ->> 'consent'), ''), 20) into v from auth.users u where u.id = new.id;
  if v is not null then new.consent_at := now(); new.consent_ver := v; end if;
  return new;
end $$;
drop trigger if exists profiles_consent on public.profiles;
create trigger profiles_consent before insert on public.profiles for each row execute function public.profile_consent();

-- ---------- a passenger's proof of identity ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('passenger-ids', 'passenger-ids', false, 5242880, array['image/jpeg'])
on conflict (id) do nothing;

create or replace function public.passenger_id_can(p_name text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select p_name = auth.uid()::text || '/id.jpg'
     and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'passenger' and p.id_status <> 'ok')
$$;
drop policy if exists "passenger ids: add own" on storage.objects;
create policy "passenger ids: add own" on storage.objects for insert to authenticated
  with check (bucket_id = 'passenger-ids' and public.passenger_id_can(name));
drop policy if exists "passenger ids: replace own" on storage.objects;
create policy "passenger ids: replace own" on storage.objects for update to authenticated
  using (bucket_id = 'passenger-ids' and public.passenger_id_can(name)) with check (bucket_id = 'passenger-ids' and public.passenger_id_can(name));
drop policy if exists "passenger ids: read own or admin" on storage.objects;
create policy "passenger ids: read own or admin" on storage.objects for select to authenticated
  using (bucket_id = 'passenger-ids' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));
drop policy if exists "passenger ids: admin deletes" on storage.objects;
create policy "passenger ids: admin deletes" on storage.objects for delete to authenticated
  using (bucket_id = 'passenger-ids' and public.is_admin());

create or replace function public.passenger_id_saved() returns text
language plpgsql security definer set search_path to 'public' as $$
declare st text;
begin
  select id_status into st from public.profiles where id = auth.uid() and role = 'passenger';
  if st is null then raise exception 'Passengers only'; end if;
  if st = 'ok' then return st; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'passenger-ids' and name = auth.uid()::text || '/id.jpg') then
    raise exception 'The photo did not arrive';
  end if;
  update public.profiles set id_status = 'pending', id_note = null where id = auth.uid();
  return 'pending';
end $$;

create or replace function public.admin_check_id(p_id uuid, p_ok boolean, p_note text default null) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  update public.profiles set id_status = case when p_ok then 'ok' else 'rejected' end,
         id_note = case when p_ok then null else nullif(left(trim(coalesce(p_note, '')), 120), '') end
   where id = p_id and role = 'passenger' and id_status in ('pending', 'ok', 'rejected');
  if not found then raise exception 'No photo to check'; end if;
end $$;

-- ---------- a driver's papers ----------
create or replace function public.driver_doc_saved(p_kind text) returns public.drivers
language plpgsql security definer set search_path to 'public' as $$
declare d public.drivers; p text := auth.uid()::text || '/' || p_kind || '.jpg'; first3 boolean := p_kind in ('ic', 'licence', 'car');
begin
  select * into d from public.drivers where id = auth.uid();
  if d.id is null then raise exception 'Drivers only'; end if;
  if p_kind is null or p_kind not in ('ic', 'licence', 'car', 'psv', 'voc', 'insurance', 'evp') then raise exception 'Unknown kind of photo'; end if;
  if first3 and d.docs_status = 'ok' then raise exception 'Your photos have already been checked'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'driver-docs' and name = p) then
    raise exception 'The photo did not arrive';
  end if;
  insert into public.driver_docs (driver_id, kind, path) values (d.id, p_kind, p)
  on conflict (driver_id, kind) do update set path = excluded.path, uploaded_at = now(), checked_at = null, note = null;
  if first3 and (select count(*) from public.driver_docs where driver_id = d.id and kind in ('ic', 'licence', 'car')) = 3 then
    update public.drivers set docs_status = 'pending', docs_note = null where id = d.id returning * into d;
  end if;
  return d;
end $$;

-- these four papers can be sent again at any time, because they run out and are renewed
create or replace function public.driver_paper_can(p_name text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select p_name in (auth.uid()::text || '/psv.jpg', auth.uid()::text || '/voc.jpg', auth.uid()::text || '/insurance.jpg', auth.uid()::text || '/evp.jpg')
     and exists (select 1 from public.drivers d where d.id = auth.uid())
$$;
drop policy if exists "driver docs: add own papers" on storage.objects;
create policy "driver docs: add own papers" on storage.objects for insert to authenticated
  with check (bucket_id = 'driver-docs' and public.driver_paper_can(name));
drop policy if exists "driver docs: replace own papers" on storage.objects;
create policy "driver docs: replace own papers" on storage.objects for update to authenticated
  using (bucket_id = 'driver-docs' and public.driver_paper_can(name)) with check (bucket_id = 'driver-docs' and public.driver_paper_can(name));

-- the passenger of a ride that is going on may look at the driver's checked vehicle permit, and at nothing else
create or replace function public.driver_evp_can(p_name text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select p_name ~ '^[0-9a-f-]{36}/evp\.jpg$'
     and exists (select 1 from public.driver_docs x where x.path = p_name and x.kind = 'evp' and x.checked_at is not null
                 -- a photo put there after the check has not been checked
                 and not exists (select 1 from storage.objects o where o.bucket_id = 'driver-docs' and o.name = p_name
                                 and coalesce(o.updated_at, o.created_at) > x.checked_at))
     and exists (select 1 from public.rides r where r.driver_id::text = split_part(p_name, '/', 1)
                 and r.passenger_id = auth.uid() and r.status in ('accepted', 'arrived', 'in_trip'))
$$;
drop policy if exists "driver docs: my driver's permit" on storage.objects;
create policy "driver docs: my driver's permit" on storage.objects for select to authenticated
  using (bucket_id = 'driver-docs' and public.driver_evp_can(name));

create or replace function public.admin_check_paper(p_driver uuid, p_kind text, p_ok boolean, p_no text default null, p_expires date default null, p_note text default null)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_kind is null or p_kind not in ('psv', 'voc', 'insurance', 'evp') then raise exception 'Unknown kind of paper'; end if;
  if not exists (select 1 from public.driver_docs where driver_id = p_driver and kind = p_kind) then raise exception 'No photo to check'; end if;
  if not coalesce(p_ok, false) then
    update public.driver_docs set checked_at = null, note = coalesce(nullif(left(trim(coalesce(p_note, '')), 120), ''), 'not clear')
     where driver_id = p_driver and kind = p_kind;
    return;
  end if;
  if p_kind <> 'voc' and p_expires is null then raise exception 'Type the end date on the paper'; end if;
  if p_kind = 'evp' and nullif(trim(coalesce(p_no, '')), '') is null then raise exception 'Type the permit number'; end if;
  update public.driver_docs set checked_at = now(), note = null where driver_id = p_driver and kind = p_kind;
  update public.drivers set
    psv_expires = case when p_kind = 'psv' then p_expires else psv_expires end,
    ins_expires = case when p_kind = 'insurance' then p_expires else ins_expires end,
    evp_expires = case when p_kind = 'evp' then p_expires else evp_expires end,
    evp_no      = case when p_kind = 'evp' then left(trim(p_no), 40) else evp_no end
   where id = p_driver;
end $$;

-- may this driver work today? Always yes while the switch is off. With it on: PSV, insurance and EVP checked and
-- not past their end date (Malaysia's date), ownership certificate checked, and a photo for passengers.
create or replace function public.driver_papers_ok(p_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select not coalesce((select need_papers from public.fares where id = 1), false)
      or exists (select 1 from public.drivers d
                 where d.id = p_id and d.face_at is not null and coalesce(d.evp_no, '') <> ''
                   and least(d.psv_expires, d.evp_expires, d.ins_expires) >= (now() at time zone 'Asia/Kuala_Lumpur')::date
                   and d.psv_expires is not null and d.evp_expires is not null and d.ins_expires is not null
                   and exists (select 1 from public.driver_docs x where x.driver_id = d.id and x.kind = 'voc' and x.checked_at is not null))
$$;

create or replace function public.driver_online_papers() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.is_online and not old.is_online and not public.driver_papers_ok(new.id) then raise exception 'PAPERS'; end if;
  return new;
end $$;
drop trigger if exists drivers_online_papers on public.drivers;
create trigger drivers_online_papers before update of is_online on public.drivers for each row execute function public.driver_online_papers();

-- used by accept_ride
create or replace function public.is_driver() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.drivers d where d.id = auth.uid() and d.approved) and public.driver_papers_ok(auth.uid());
$$;

-- requests go only to drivers who may work today: one line added to the live function, whatever else it holds
do $$
declare src text; needle text := 'where d.approved and d.is_online'; n integer;
begin
  src := pg_get_functiondef('public.dispatch_run()'::regprocedure);
  if position('driver_papers_ok' in src) = 0 then
    n := (length(src) - length(replace(src, needle, ''))) / length(needle);
    if n <> 1 then raise exception 'dispatch_run has changed: expected one "%", found %', needle, n; end if;
    execute replace(src, needle, needle || ' and public.driver_papers_ok(d.id)');
  end if;
end $$;

-- ---------- rides: the permit on the receipt, and booking for somebody else ----------
create or replace function public.ride_new_apad() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  new.driver_evp := null;                       -- never taken from the phone that books
  if coalesce((select need_id from public.fares where id = 1), false) and not public.is_desk()
     and not exists (select 1 from public.profiles p where p.id = auth.uid() and p.id_status in ('pending', 'ok')) then
    raise exception 'NEED_ID';
  end if;
  return new;
end $$;
drop trigger if exists rides_before_insert_apad on public.rides;
create trigger rides_before_insert_apad before insert on public.rides for each row execute function public.ride_new_apad();

create or replace function public.ride_keep_evp() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.status = 'accepted' and old.status is distinct from 'accepted' then
    new.driver_evp := (select evp_no from public.drivers where id = new.driver_id);
  end if;
  -- when a driver's account is deleted the plate is taken off the ride: the permit number goes with it
  if new.driver_plate is null and old.driver_plate is not null then new.driver_evp := null; end if;
  -- and when a passenger's account is deleted, so are the name and phone of whoever they booked for
  if new.passenger_name = 'Deleted account' and old.passenger_name is distinct from 'Deleted account' then
    new.guest_name := null;
    delete from public.ride_guests where ride_id = new.id;
  end if;
  return new;
end $$;
drop trigger if exists rides_keep_evp on public.rides;
create trigger rides_keep_evp before update of status, driver_plate, passenger_name on public.rides for each row execute function public.ride_keep_evp();

-- as before for a front desk; new: anyone may book for another person, whose name and phone go with the ride
create or replace function public.ride_pay_before() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare f public.fares; due numeric; gphone text;
begin
  new.paid_online := 0;
  new.paid_at := null;
  due := greatest(0, new.fare - new.discount + new.fee_due);
  new.credit_used := least(due, greatest(0, coalesce((select sum(amount) from public.credits where user_id = auth.uid()), 0)));
  due := due - new.credit_used;
  gphone := regexp_replace(coalesce(new.guest_phone, ''), '[^0-9+]', '', 'g');
  new.guest_phone := null;
  new.guest_name := nullif(trim(coalesce(new.guest_name, '')), '');
  if public.is_desk() then
    -- a front desk books for a guest and always pays in full from its credit
    if new.guest_name is null or length(new.guest_name) < 2 or length(new.guest_name) > 60 or length(gphone) < 7 or length(gphone) > 20 then
      raise exception 'DESK_GUEST';
    end if;
    if due > 0 then raise exception 'DESK_CREDIT'; end if;
    new.desk := true;
    new.payment_method := 'online';
    new.passenger_name := new.guest_name;
    perform set_config('caocao.guest_phone', gphone, true);
    return new;
  end if;
  new.desk := false;
  if new.guest_name is not null and (length(new.guest_name) < 2 or length(new.guest_name) > 60 or length(gphone) < 7 or length(gphone) > 20) then
    raise exception 'DESK_GUEST';
  end if;
  perform set_config('caocao.guest_phone', case when new.guest_name is null then '' else gphone end, true);
  if new.payment_method = 'online' then
    select * into f from public.fares where id = 1;
    if not coalesce(f.online_pay, false) then raise exception 'ONLINE_OFF'; end if;
    if due > 0 then
      if due < coalesce(f.online_min, 10) then raise exception 'ONLINE_MIN'; end if;
      new.status := 'unpaid';
    end if;
  end if;
  return new;
end $$;

create or replace function public.ride_pay_after() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare gphone text := coalesce(current_setting('caocao.guest_phone', true), '');
begin
  if new.credit_used > 0 and new.passenger_id is not null then
    insert into public.credits (user_id, amount, reason, ride_id) values (new.passenger_id, -new.credit_used, 'ride', new.id);
  end if;
  if new.guest_name is not null and gphone <> '' then
    insert into public.ride_guests (ride_id, phone) values (new.id, gphone) on conflict (ride_id) do nothing;
  end if;
  return null;
end $$;

create or replace function public.ride_contact(p_ride_id uuid) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare r public.rides;
begin
  select * into r from public.rides where id = p_ride_id;
  if r.id is null or r.status not in ('accepted', 'arrived', 'in_trip') then return null; end if;
  if auth.uid() = r.driver_id and (r.desk or r.guest_name is not null) then
    return (select phone from public.ride_guests where ride_id = r.id);
  end if;
  return null;
end $$;

-- what a passenger is told about the driver once a ride is taken
create or replace function public.ride_driver_info(p_ride_id uuid) returns json
language plpgsql stable security definer set search_path to 'public' as $$
declare r public.rides; d public.drivers; av numeric; n integer;
begin
  select * into r from public.rides where id = p_ride_id and passenger_id = auth.uid() and driver_id is not null
     and status in ('accepted', 'arrived', 'in_trip');
  if r.id is null then return null; end if;
  select * into d from public.drivers where id = r.driver_id;
  select round(avg(x.rating), 1), count(x.rating) into av, n from public.rides x where x.driver_id = r.driver_id and x.status = 'completed' and x.rating is not null;
  return json_build_object('rating', av, 'ratings', n, 'evp_no', d.evp_no, 'evp_expires', d.evp_expires,
    'evp_photo', (select path from public.driver_docs where driver_id = d.id and kind = 'evp' and checked_at is not null));
end $$;

-- ---------- complaints and notices ----------
create or replace function public.support_send(p_kind text, p_body text, p_ride uuid default null) returns bigint
language plpgsql security definer set search_path to 'public' as $$
declare v bigint; b text := trim(coalesce(p_body, ''));
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  if p_kind is null or p_kind not in ('complaint', 'feedback', 'question') then raise exception 'Choose what it is about'; end if;
  if char_length(b) < 5 then raise exception 'SUPPORT_SHORT'; end if;
  if (select count(*) from public.support_msgs where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 10 then raise exception 'SUPPORT_MANY'; end if;
  if p_ride is not null and not exists (select 1 from public.rides where id = p_ride and (passenger_id = auth.uid() or driver_id = auth.uid())) then
    raise exception 'That is not one of your rides';
  end if;
  insert into public.support_msgs (user_id, ride_id, kind, body) values (auth.uid(), p_ride, p_kind, left(b, 2000)) returning id into v;
  return v;
end $$;

create or replace function public.admin_support_reply(p_id bigint, p_reply text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if char_length(trim(coalesce(p_reply, ''))) < 2 then raise exception 'Type a reply'; end if;
  update public.support_msgs set reply = left(trim(p_reply), 2000), replied_at = now(), replied_by = auth.uid() where id = p_id;
  if not found then raise exception 'No such message'; end if;
end $$;

create or replace function public.admin_notice(p_title text, p_body text, p_starts date default null) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  insert into public.driver_notices (title, body, starts_on, created_by) values (left(trim(p_title), 120), left(trim(p_body), 1000), p_starts, auth.uid());
end $$;

create or replace function public.admin_del_notice(p_id bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  delete from public.driver_notices where id = p_id;
end $$;

-- the two strict rules; switch them on when the licence is granted and drivers hold their permits
create or replace function public.admin_set_apad(p_papers boolean, p_id boolean) returns public.fares
language plpgsql security definer set search_path to 'public' as $$
declare f public.fares;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  update public.fares set need_papers = coalesce(p_papers, false), need_id = coalesce(p_id, false) where id = 1 returning * into f;
  if f.need_papers then update public.drivers d set is_online = false where d.is_online and not public.driver_papers_ok(d.id); end if;
  return f;
end $$;

-- ---------- who may call what ----------
revoke all on function public.give_consent(text), public.passenger_id_can(text), public.passenger_id_saved(), public.admin_check_id(uuid, boolean, text),
  public.driver_paper_can(text), public.driver_evp_can(text), public.admin_check_paper(uuid, text, boolean, text, date, text), public.driver_papers_ok(uuid),
  public.ride_driver_info(uuid), public.support_send(text, text, uuid), public.admin_support_reply(bigint, text),
  public.admin_notice(text, text, date), public.admin_del_notice(bigint), public.admin_set_apad(boolean, boolean),
  public.profile_consent(), public.driver_online_papers(), public.ride_new_apad(), public.ride_keep_evp() from public, anon;
grant execute on function public.give_consent(text), public.passenger_id_can(text), public.passenger_id_saved(), public.admin_check_id(uuid, boolean, text),
  public.driver_paper_can(text), public.driver_evp_can(text), public.admin_check_paper(uuid, text, boolean, text, date, text),
  public.ride_driver_info(uuid), public.support_send(text, text, uuid), public.admin_support_reply(bigint, text),
  public.admin_notice(text, text, date), public.admin_del_notice(bigint), public.admin_set_apad(boolean, boolean) to authenticated;
revoke all on function public.driver_papers_ok(uuid), public.profile_consent(), public.driver_online_papers(), public.ride_new_apad(), public.ride_keep_evp() from authenticated;

commit;
