-- Caocao Car Team: database fixes found on 17 Dec 2026.
-- APPLIED to the live database on 18 Dec 2026 (migration server_fixes_dec17_second_review), with Jerry's OK. The parts under "NEEDS JERRY'S DECISION" were not applied.
-- (Kept here as a record; running it again is harmless. Web fixes went live the same day.)
-- Each part stands alone; a part can be left out.

begin;

-- 1. A passenger could book a ride that skips dispatch: the "offered to" fields were taken from the phone.
--    That could freeze a chosen driver, or break dispatch for every driver (offer_round near the integer limit).
--    Fix: the server always starts a new ride unoffered. (toll_ok stays: it is the passenger's own "no tolls" choice.)
create or replace function public.ride_new_unoffered()
returns trigger language plpgsql set search_path to 'public' as $$
begin
  new.offered_to := null;
  new.offer_expires := null;
  new.offer_round := 0;
  return new;
end $$;
drop trigger if exists rides_before_insert_unoffered on public.rides;
create trigger rides_before_insert_unoffered before insert on public.rides
  for each row execute function public.ride_new_unoffered();

-- 2. A driver could tap "Arrived" from anywhere, then end the ride as a no-show and the passenger paid the fees.
--    Fix: "Arrived" (and the no-show) need the driver's last location within 500 m of the pickup, sent in the last 3 minutes.
create or replace function public.driver_near_pickup(r public.rides)
returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists (
    select 1 from public.drivers d
    where d.id = r.driver_id
      and coalesce(
            case when r.driver_loc_at > now() - interval '3 minutes' then public.km_between(r.driver_lat, r.driver_lng, r.pickup_lat, r.pickup_lng) end,
            case when d.loc_at > now() - interval '3 minutes' then public.km_between(d.lat, d.lng, r.pickup_lat, r.pickup_lng) end,
            999) <= 0.5)
$$;
revoke all on function public.driver_near_pickup(public.rides) from public, anon, authenticated;

create or replace function public.arrived_needs_pickup()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if old.status = 'accepted' and new.status = 'arrived' and not public.driver_near_pickup(new) then
    raise exception 'NOT_AT_PICKUP';
  end if;
  if old.status = 'arrived' and new.status = 'cancelled' and new.noshow and not public.driver_near_pickup(new) then
    raise exception 'NOT_AT_PICKUP';
  end if;
  return new;
end $$;
drop trigger if exists rides_arrived_needs_pickup on public.rides;
create trigger rides_arrived_needs_pickup before update of status on public.rides
  for each row execute function public.arrived_needs_pickup();

-- 3. Two bookings sent at the same moment could both spend the same ride credit.
--    Fix: take the passenger's credit lock before counting the balance (the same lock advance_ride already uses).
create or replace function public.ride_credit_lock()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if auth.uid() is not null then
    perform pg_advisory_xact_lock(hashtext('credit:' || auth.uid()::text));
  end if;
  return new;
end $$;
-- Postgres fires BEFORE triggers in name order: this name sorts before rides_before_insert_pay.
drop trigger if exists rides_before_insert_a_lock on public.rides;
create trigger rides_before_insert_a_lock before insert on public.rides
  for each row execute function public.ride_credit_lock();

-- 4. A driver's late tap could accept an offer that had already run out.
create or replace function public.offer_still_live()
returns trigger language plpgsql set search_path to 'public' as $$
begin
  if old.status = 'requested' and new.status = 'accepted' and old.offer_expires is not null and old.offer_expires < now() then
    raise exception 'This ride is no longer available';
  end if;
  return new;
end $$;
drop trigger if exists rides_offer_still_live on public.rides;
create trigger rides_offer_still_live before update of status on public.rides
  for each row execute function public.offer_still_live();

-- 5. Rating and tip could be changed again and again, forever.
--    Fix: once only, within 48 hours of the end of the ride.
create or replace function public.rate_ride(p_ride_id uuid, p_rating integer, p_tip numeric default 0)
returns public.rides language plpgsql security definer set search_path to 'public' as $$
declare r public.rides;
begin
  if p_rating is not null and p_rating not between 1 and 5 then raise exception 'Rating must be 1 to 5'; end if;
  if coalesce(p_tip, 0) < 0 or coalesce(p_tip, 0) > 100 then raise exception 'Tip must be between RM 0 and RM 100'; end if;
  update public.rides set rating = p_rating, tip = coalesce(p_tip, 0)
  where id = p_ride_id and passenger_id = auth.uid() and status = 'completed'
    and rating is null and coalesce(tip, 0) = 0
    and completed_at > now() - interval '48 hours'
  returning * into r;
  if r.id is null then raise exception 'You cannot rate this ride'; end if;
  return r;
end $$;

-- 6. An approved driver could change the car and plate the passenger sees, with no new check.
--    Fix: drivers cannot change them themselves (the app never does); the admin changes them.
revoke update (car_model, plate) on public.drivers from authenticated;
-- check afterwards (should say false): select has_column_privilege('authenticated','public.drivers','plate','UPDATE');

-- 7. When a ride is cancelled after the trip started, the far-pickup, waiting and toll amounts
--    already taken from ride credit were not given back.
create or replace function public.ride_give_back(p_ride uuid, p_fee numeric)
returns numeric language plpgsql security definer set search_path to 'public' as $$
declare r public.rides; total numeric; take numeric := 0;
begin
  select * into r from public.rides where id = p_ride;
  if r.id is null or r.passenger_id is null then return 0; end if;
  total := coalesce(r.credit_used, 0) + coalesce(r.paid_online, 0)
         + coalesce(r.far_credit, 0) + coalesce(r.wait_credit, 0) + coalesce(r.toll_credit, 0);
  if total <= 0 then return 0; end if;
  if coalesce(p_fee, 0) > 0 and total >= p_fee then
    take := p_fee;
    update public.rides set fee_settled = true where id = r.id;
  end if;
  if total - take > 0 then
    insert into public.credits (user_id, amount, reason, ride_id) values (r.passenger_id, total - take, 'cancelled ride', r.id);
  end if;
  return total - take;
end $$;

commit;

-- NEEDS JERRY'S DECISION, not part of the fixes above:
-- a) Fare floor. The server only checks the phone's distance against the straight line between pickup and drop-off,
--    so a modified phone can pay the straight-line price (road trips are usually 20-40% longer).
--    One option, in ride_check_route: floor distance_km at 1.25 x the straight line.
-- b) A clock for the server. pg_cron is not switched on, so dispatch only runs while some driver's app is open,
--    and nothing clears old unpaid or never-taken rides or old payments (3 payments are stuck since before 16 Dec).
--    Switch on pg_cron (Database > Extensions) and schedule: select public.dispatch_run(); every minute, plus a cleanup.
-- c) Tips are shown to drivers but never taken from the passenger or paid to the driver. Decide: cash only (say so),
--    or take them from ride credit and add them to what the company owes the driver.
-- d) Deleting a driver deletes their settlement history (ON DELETE CASCADE), so money they owe disappears.
--    Safer: refuse to delete a driver who still owes or is owed money.
