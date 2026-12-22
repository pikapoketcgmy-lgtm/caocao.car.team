-- Takes back what db/2026-12-22-apad.sql changed in the way the app works, should something go wrong with it. Put the earlier
-- website back first (see server/README.md). The changed functions become again what they were live on 22 December 2026.
-- The new columns, tables, photos and what people wrote stay: the earlier website does not look at them, they are deleted
-- together with an account as before, and db/2026-12-22-apad.sql can be run again later. Safe to run twice.
begin;
drop trigger if exists drivers_online_papers on public.drivers;
drop trigger if exists rides_before_insert_apad on public.rides;
drop trigger if exists profiles_consent on public.profiles;
-- rides_keep_evp stays: it takes the permit number, and the name of whoever a ride was booked for, off the rides of a
-- deleted account
alter table public.fares drop constraint if exists fares_commission_cap;
alter table public.fares drop constraint if exists fares_peak_cap;
update public.fares set need_papers = false, need_id = false where id = 1;

CREATE OR REPLACE FUNCTION public.is_driver()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from public.drivers d
    where d.id = auth.uid() and d.approved
  );
$function$;

CREATE OR REPLACE FUNCTION public.ride_pay_before()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare f public.fares; due numeric; gphone text;
begin
  new.paid_online := 0;
  new.paid_at := null;
  due := greatest(0, new.fare - new.discount + new.fee_due);
  new.credit_used := least(due, greatest(0, coalesce((select sum(amount) from public.credits where user_id = auth.uid()), 0)));
  due := due - new.credit_used;
  gphone := regexp_replace(coalesce(new.guest_phone, ''), '[^0-9+]', '', 'g');
  new.guest_phone := null;
  if public.is_desk() then
    -- a front desk books for a guest and always pays in full from its credit
    new.guest_name := nullif(trim(coalesce(new.guest_name, '')), '');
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
  new.guest_name := null;
  new.desk := false;
  perform set_config('caocao.guest_phone', '', true);
  if new.payment_method = 'online' then
    select * into f from public.fares where id = 1;
    if not coalesce(f.online_pay, false) then raise exception 'ONLINE_OFF'; end if;
    if due > 0 then
      if due < coalesce(f.online_min, 10) then raise exception 'ONLINE_MIN'; end if;
      new.status := 'unpaid';
    end if;
  end if;
  return new;
end $function$;

CREATE OR REPLACE FUNCTION public.ride_pay_after()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare gphone text := coalesce(current_setting('caocao.guest_phone', true), '');
begin
  if new.credit_used > 0 and new.passenger_id is not null then
    insert into public.credits (user_id, amount, reason, ride_id) values (new.passenger_id, -new.credit_used, 'ride', new.id);
  end if;
  if new.desk and gphone <> '' then
    insert into public.ride_guests (ride_id, phone) values (new.id, gphone) on conflict (ride_id) do nothing;
  end if;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.ride_contact(p_ride_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.rides;
begin
  select * into r from public.rides where id = p_ride_id;
  if r.id is null or r.status not in ('accepted', 'arrived', 'in_trip') then return null; end if;
  if auth.uid() = r.driver_id and r.desk then
    return (select phone from public.ride_guests where ride_id = r.id);
  end if;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.driver_doc_saved(p_kind text)
 RETURNS drivers
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare d public.drivers; p text := auth.uid()::text || '/' || p_kind || '.jpg';
begin
  select * into d from public.drivers where id = auth.uid();
  if d.id is null then raise exception 'Drivers only'; end if;
  if p_kind not in ('ic', 'licence', 'car') then raise exception 'Unknown kind of photo'; end if;
  if d.docs_status = 'ok' then raise exception 'Your photos have already been checked'; end if;
  if not exists (select 1 from storage.objects where bucket_id = 'driver-docs' and name = p) then
    raise exception 'The photo did not arrive';
  end if;
  insert into public.driver_docs (driver_id, kind, path) values (d.id, p_kind, p)
  on conflict (driver_id, kind) do update set path = excluded.path, uploaded_at = now();
  if (select count(*) from public.driver_docs where driver_id = d.id) = 3 then
    update public.drivers set docs_status = 'pending', docs_note = null where id = d.id returning * into d;
  end if;
  return d;
end $function$;

-- the one line that was added to dispatch_run comes out again
do $$
declare src text := pg_get_functiondef('public.dispatch_run()'::regprocedure);
begin
  if position(' and public.driver_papers_ok(d.id)' in src) > 0 then
    execute replace(src, ' and public.driver_papers_ok(d.id)', '');
  end if;
end $$;
-- nobody can send new papers, identity photos, complaints or notices any more
drop policy if exists "passenger ids: add own" on storage.objects;
drop policy if exists "passenger ids: replace own" on storage.objects;
drop policy if exists "driver docs: add own papers" on storage.objects;
drop policy if exists "driver docs: replace own papers" on storage.objects;
drop policy if exists "driver docs: my driver's permit" on storage.objects;
revoke execute on function public.support_send(text, text, uuid), public.passenger_id_saved(), public.ride_driver_info(uuid),
  public.admin_set_apad(boolean, boolean), public.admin_notice(text, text, date) from authenticated;
commit;
