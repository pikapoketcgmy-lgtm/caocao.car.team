-- Takes back db/account-delete.sql, should something go wrong with it. Put the old website back first (see server/README.md).
-- The admin page's delete button gets its old function again (as it was live on 22 December 2026) and nobody can delete
-- their account in the app. The changed links on credits and settlements stay: they only keep more, and older code works
-- with them. The two lists in the schema private stay too, since they may hold people who are still owed money.
CREATE OR REPLACE FUNCTION public.admin_delete_user(p_id uuid, p_ban boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
declare who record;
begin
  if not public.is_admin() then raise exception 'Admins only'; end if;
  if p_id = auth.uid() then raise exception 'You cannot delete your own account here'; end if;
  if exists (select 1 from public.admins where user_id = p_id) then raise exception 'This account is an admin'; end if;
  if exists (select 1 from public.rides where (passenger_id = p_id or driver_id = p_id)
             and status in ('requested', 'accepted', 'arrived', 'in_trip')) then
    raise exception 'This account has a ride in progress. Finish or cancel it first';
  end if;
  select u.email, p.full_name, p.role into who
    from auth.users u left join public.profiles p on p.id = u.id where u.id = p_id;
  if not found then raise exception 'No such account'; end if;
  if p_ban and who.email is not null then
    insert into public.banned_logins (login, full_name, role, created_by)
    values (lower(who.email), who.full_name, who.role, auth.uid())
    on conflict (login) do nothing;
  end if;
  update public.rides set passenger_name = 'Deleted account' where passenger_id = p_id;
  update public.rides set driver_name = 'Deleted account', driver_car = null, driver_plate = null where driver_id = p_id;
  delete from auth.users where id = p_id;
end $function$;
drop function if exists public.account_close_self(uuid);
drop function if exists public.account_close_info();
