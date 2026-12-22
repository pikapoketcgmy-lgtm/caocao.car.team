-- People can delete their own account in the app. Live since 22 December 2026: see server/README.md.
--
-- What goes at once: the login, name, phone or email, password, car, plate, photos, chat messages and photos the person
-- sent, notification addresses, call set-up messages, and bookings that no driver took and no money was paid for.
-- What stays, without the person: rides, payments, ride credit entries and settlements (the company's books).
-- What stays with the person's name, for staff only and only for a while (private.closed_accounts):
--   * money still to be paid, either way .......... until staff mark it as settled, 12 months at most
--   * a driver who carried passengers ............. until 90 days after the last ride
--   * a ride with an SOS alert .................... until 12 months after the alert
-- The app tells the person which of these apply before they confirm. The periods are set in private.account_state.

-- 1. The company's books survive the account: these rows used to be deleted together with the person.
alter table public.credits alter column user_id drop not null;
alter table public.credits drop constraint credits_user_id_fkey;
alter table public.credits add constraint credits_user_id_fkey foreign key (user_id) references public.profiles(id) on delete set null;
alter table public.settlements alter column driver_id drop not null;
alter table public.settlements drop constraint settlements_driver_id_fkey;
alter table public.settlements add constraint settlements_driver_id_fkey foreign key (driver_id) references public.profiles(id) on delete set null;

-- 2. Two lists only the database itself can open (schema private, no rights for anybody else).
create table if not exists private.closed_accounts (
  id bigint generated always as identity primary key,
  closed_at timestamptz not null default now(),
  closed_by text not null check (closed_by in ('self', 'admin')),
  role text,
  refund numeric not null default 0,      -- ride credit still to be paid back to the person
  owed numeric not null default 0,        -- driver: plus = owes the company, minus = the company owes the driver
  fees numeric not null default 0,        -- cancellation fees that were never paid (nobody is chased for these)
  money_until timestamptz,                -- the details below are kept for the money until then
  money_done_at timestamptz,
  drove_until timestamptz, rides uuid[],      -- because they drove passengers: until then, and which rides
  sos_until timestamptz, sos_rides uuid[],    -- because of an SOS alert: until then, and which rides
  old_id uuid,                            -- finds the chat and alert of those SOS rides again; gone when sos_until is over
  login text, full_name text, phone text, car text, plate text,
  wiped_at timestamptz                    -- the details above are gone since
);
create table if not exists private.files_to_delete (
  bucket text not null, name text not null, added_at timestamptz not null default now(),
  primary key (bucket, name)
);
alter table private.closed_accounts enable row level security;
alter table private.files_to_delete enable row level security;
revoke all on private.closed_accounts, private.files_to_delete from public, anon, authenticated, service_role;

-- 3. Where an account stands: what stops it from being deleted now, the money in it, and what has to be kept.
create or replace function private.account_state(p_id uuid)
returns jsonb language plpgsql stable set search_path to 'public' as $function$
declare v_role text; v_credit numeric; v_fees numeric; v_owed numeric := 0; v_block text; v_money timestamptz;
        v_drove timestamptz; v_rides uuid[]; v_sos timestamptz; v_sos_rides uuid[];
begin
  select role into v_role from public.profiles where id = p_id;
  if exists (select 1 from public.admins where user_id = p_id) then v_block := 'ADMIN';
  elsif exists (select 1 from public.rides where (passenger_id = p_id or driver_id = p_id)
                and status in ('requested', 'accepted', 'arrived', 'in_trip')) then v_block := 'RIDE';
  -- money on its way would arrive after the account is gone; an open payment page is over after half an hour
  elsif exists (select 1 from public.payments where user_id = p_id and status in ('new', 'sent')
                and created_at > now() - interval '30 minutes') then v_block := 'PAYMENT';
  end if;
  -- a booking that was never paid for gives its credit back first
  v_credit := greatest(0, coalesce((select sum(amount) from public.credits where user_id = p_id), 0)
            + coalesce((select sum(credit_used) from public.rides where passenger_id = p_id and status = 'unpaid'), 0));
  v_fees := coalesce((select sum(cancel_fee) from public.rides
                      where passenger_id = p_id and status = 'cancelled' and cancel_fee > 0 and not fee_settled), 0);
  if exists (select 1 from public.drivers where id = p_id) then v_owed := round(coalesce(public.driver_owed(p_id), 0), 2); end if;
  if v_credit > v_fees or v_owed <> 0 then v_money := now() + interval '12 months'; end if;
  select max(coalesce(completed_at, started_at, arrived_at)) + interval '90 days', array_agg(id) into v_drove, v_rides from public.rides
   where driver_id = p_id and coalesce(completed_at, started_at, arrived_at) > now() - interval '90 days';
  select max(s.created_at) + interval '12 months', array_agg(distinct r.id) into v_sos, v_sos_rides from public.sos_alerts s join public.rides r on r.id = s.ride_id
   where (r.passenger_id = p_id or r.driver_id = p_id) and s.created_at > now() - interval '12 months';
  return jsonb_build_object('block', v_block, 'role', v_role, 'refund', greatest(0, v_credit - v_fees),
    'fees', greatest(0, v_fees - v_credit), 'owed', v_owed, 'money_until', v_money,
    'drove_until', v_drove, 'rides', to_jsonb(coalesce(v_rides, '{}')), 'safety_until', v_sos, 'sos_rides', to_jsonb(coalesce(v_sos_rides, '{}')));
end $function$;

-- 4. Take out what a person left behind: chat, photos, SOS details, technical notes. p_keep: rides that stay as they are
--    for now, because of an SOS alert on them.
create or replace function private.account_scrub(p_id uuid, p_keep uuid[])
returns void language plpgsql set search_path to 'public' as $function$
begin
  if p_id is null then return; end if;
  insert into private.files_to_delete (bucket, name)
    select o.bucket_id, o.name from storage.objects o
     where (o.owner_id = p_id::text or (o.bucket_id in ('driver-docs', 'driver-faces') and split_part(o.name, '/', 1) = p_id::text))
       and not (o.bucket_id = 'chat-photos' and split_part(o.name, '/', 1) = any (coalesce(p_keep, '{}')::text[]))
    on conflict do nothing;
  delete from public.messages where sender_id = p_id and not ride_id = any (coalesce(p_keep, '{}'));
  update public.sos_alerts set user_id = null, user_name = 'Deleted account', lat = null, lng = null
   where user_id = p_id and (ride_id is null or not ride_id = any (coalesce(p_keep, '{}')));
  delete from public.call_signals where from_id = p_id;
  delete from public.push_log where to_id = p_id;
  delete from public.client_notes where user_id = p_id;
end $function$;

-- 5. Forget what was kept: each reason ends by itself, and the name and contact details go with the last one.
create or replace function private.closed_accounts_wipe()
returns void language plpgsql set search_path to 'public' as $function$
declare c record;
begin
  for c in select id, old_id from private.closed_accounts where old_id is not null and sos_until < now() for update skip locked loop
    perform private.account_scrub(c.old_id, null);
    update private.closed_accounts set old_id = null, sos_rides = null where id = c.id;
  end loop;
  update private.closed_accounts set rides = null where rides is not null and drove_until < now();
  update private.closed_accounts set login = null, full_name = null, phone = null, car = null, plate = null, wiped_at = now()
   where wiped_at is null and (money_until is null or money_until < now() or money_done_at is not null)
     and (drove_until is null or drove_until < now()) and (sos_until is null or sos_until < now());
end $function$;

-- 6. Close an account. Everything here happens together or not at all.
create or replace function private.account_close(p_id uuid, p_by text)
returns void language plpgsql set search_path to 'public', 'auth' as $function$
declare st jsonb; who record; r record; v_sos uuid[]; v_keep boolean;
begin
  -- nothing may be booked, paid or accepted on this account while it is being closed
  perform pg_advisory_xact_lock(hashtext('credit:' || p_id::text));
  perform 1 from public.payments where user_id = p_id for update;
  perform 1 from public.rides where offered_to = p_id for update;
  perform 1 from public.profiles where id = p_id for update;
  st := private.account_state(p_id);
  if st ->> 'block' is not null then raise exception '%', 'CLOSE_' || (st ->> 'block'); end if;
  for r in select id from public.rides where passenger_id = p_id and status = 'unpaid' loop
    update public.rides set status = 'cancelled', cancelled_by = 'passenger', offered_to = null, offer_expires = null where id = r.id;
    perform public.ride_give_back(r.id, 0);
  end loop;
  select u.email, p.full_name, p.phone, p.role, d.car_model, d.plate into who
    from auth.users u left join public.profiles p on p.id = u.id left join public.drivers d on d.id = u.id where u.id = p_id;
  if not found then raise exception 'No such account'; end if;

  v_keep := coalesce(st ->> 'money_until', st ->> 'drove_until', st ->> 'safety_until') is not null;
  v_sos := array(select jsonb_array_elements_text(st -> 'sos_rides')::uuid);
  insert into private.closed_accounts (closed_by, role, refund, owed, fees, money_until, drove_until, rides, sos_until, sos_rides, old_id,
                                       login, full_name, phone, car, plate, wiped_at)
  values (p_by, who.role, (st ->> 'refund')::numeric, (st ->> 'owed')::numeric, (st ->> 'fees')::numeric,
          (st ->> 'money_until')::timestamptz, (st ->> 'drove_until')::timestamptz,
          nullif(array(select jsonb_array_elements_text(st -> 'rides')::uuid), '{}'),
          (st ->> 'safety_until')::timestamptz, nullif(v_sos, '{}'), case when st ->> 'safety_until' is not null then p_id end,
          case when v_keep then lower(who.email) end, case when v_keep then who.full_name end,
          case when v_keep then who.phone end, case when v_keep then who.car_model end, case when v_keep then who.plate end,
          case when not v_keep then now() end);

  perform private.account_scrub(p_id, v_sos);

  -- a booking no driver took and no money was paid for is nobody's record: it goes completely
  delete from public.rides x where x.passenger_id = p_id and x.status = 'cancelled' and x.driver_id is null
     and x.accepted_at is null and x.driver_name is null      -- (a driver who deleted their account first still took it)
     and x.cancel_fee = 0 and x.credit_used = 0 and x.paid_online = 0
     and not exists (select 1 from public.sos_alerts s where s.ride_id = x.id)
     and not exists (select 1 from public.payments y where y.ride_id = x.id and y.status = 'paid');
  delete from public.ride_guests g using public.rides x where x.id = g.ride_id and x.passenger_id = p_id;
  update public.rides set passenger_name = 'Deleted account', guest_name = null, guest_phone = null, share_token = null
   where passenger_id = p_id;
  update public.rides set driver_name = 'Deleted account', driver_car = null, driver_plate = null,
         driver_lat = null, driver_lng = null, driver_loc_at = null, share_token = null where driver_id = p_id;
  update public.rides set offered_to = null, offer_expires = null where offered_to = p_id;
  update public.payments set payment_url = null, bank_code = null,
         note = case when status in ('new', 'sent') then 'account deleted' else note end where user_id = p_id;
  -- the login, and with it the profile, driver details, photos list, offers and notification addresses
  delete from auth.users where id = p_id;
  perform private.closed_accounts_wipe();
end $function$;
revoke all on function private.account_state(uuid), private.account_scrub(uuid, uuid[]), private.closed_accounts_wipe(),
  private.account_close(uuid, text) from public;

-- 7. For the app: what the person is told before they confirm. Only ever about the caller's own account. It does not say
--    that there was an SOS alert: the other person on the ride may have raised it, and must not be given away.
create or replace function public.account_close_info()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  return private.account_state(auth.uid()) - 'rides' - 'sos_rides' - 'fees';
end $function$;
-- For the server function "account" only: it has checked who is asking.
create or replace function public.account_close_self(p_user uuid)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if p_user is null then raise exception 'Log in first'; end if;
  perform private.account_close(p_user, 'self');
end $function$;
create or replace function public.account_files_left()
returns table(bucket text, name text) language sql stable security definer set search_path to 'public' as $function$
  select f.bucket, f.name from private.files_to_delete f order by f.added_at limit 500;
$function$;
create or replace function public.account_files_gone(p_bucket text, p_names text[])
returns void language sql security definer set search_path to 'public' as $function$
  delete from private.files_to_delete where bucket = p_bucket and name = any (p_names);
$function$;

-- 8. For the admin page. Deleting an account there now does exactly the same as in the app.
create or replace function public.admin_delete_user(p_id uuid, p_ban boolean default false)
returns void language plpgsql security definer set search_path to 'public', 'auth' as $function$
declare who record; v_block text;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_id = auth.uid() then raise exception 'You cannot delete your own account here'; end if;
  select u.email, p.full_name, p.role into who
    from auth.users u left join public.profiles p on p.id = u.id where u.id = p_id;
  if not found then raise exception 'No such account'; end if;
  v_block := private.account_state(p_id) ->> 'block';
  if v_block = 'ADMIN' then raise exception 'This account is an admin'; end if;
  if v_block = 'RIDE' then raise exception 'This account has a ride in progress. Finish or cancel it first'; end if;
  if v_block = 'PAYMENT' then raise exception 'This account has an online payment under way. Try again in 30 minutes'; end if;
  if p_ban and who.email is not null then
    insert into public.banned_logins (login, full_name, role, created_by)
    values (lower(who.email), who.full_name, who.role, auth.uid())
    on conflict (login) do nothing;
  end if;
  perform private.account_close(p_id, 'admin');
end $function$;
-- Deleted accounts whose details are still kept, newest first. Forgets the ones whose time is up first.
create or replace function public.admin_closed()
returns table(id bigint, closed_at timestamptz, closed_by text, role text, full_name text, shown text, phone text, car text, plate text,
              refund numeric, owed numeric, money_open boolean, kept_until timestamptz, rides uuid[], banned boolean)
language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  perform private.closed_accounts_wipe();
  return query
    select c.id, c.closed_at, c.closed_by, c.role, c.full_name,
           case when c.login like 'tel.%@caocaocarteam.com' then '+' || split_part(substr(c.login, 5), '@', 1) else c.login end,
           c.phone, c.car, c.plate, c.refund, c.owed, c.money_until is not null and c.money_done_at is null,
           greatest(case when c.money_done_at is null then c.money_until end, c.drove_until, c.sos_until),
           coalesce(c.rides, '{}') || coalesce(c.sos_rides, '{}'),
           exists (select 1 from public.banned_logins b where b.login = c.login)
    from private.closed_accounts c where c.wiped_at is null order by c.closed_at desc;
end $function$;
create or replace function public.admin_closed_settled(p_id bigint)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  update private.closed_accounts set money_done_at = now() where id = p_id and money_done_at is null;
  perform private.closed_accounts_wipe();
end $function$;
create or replace function public.admin_closed_ban(p_id bigint)
returns void language plpgsql security definer set search_path to 'public' as $function$
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  insert into public.banned_logins (login, full_name, role, created_by)
    select c.login, c.full_name, c.role, auth.uid() from private.closed_accounts c where c.id = p_id and c.login is not null
    on conflict (login) do nothing;
  if not found then raise exception 'This number is no longer kept, or is already blocked'; end if;
end $function$;

revoke all on function public.account_close_info(), public.account_close_self(uuid), public.account_files_left(), public.account_files_gone(text, text[]),
  public.admin_delete_user(uuid, boolean), public.admin_closed(), public.admin_closed_settled(bigint), public.admin_closed_ban(bigint) from public, anon, authenticated;
grant execute on function public.account_close_info(), public.admin_delete_user(uuid, boolean), public.admin_closed(),
  public.admin_closed_settled(bigint), public.admin_closed_ban(bigint) to authenticated;
grant execute on function public.account_close_self(uuid), public.account_files_left(), public.account_files_gone(text, text[]) to service_role;
