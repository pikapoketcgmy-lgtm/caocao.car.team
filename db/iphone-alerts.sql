-- Alerts for the iPhone app. NOT applied yet: see server/README.md.
-- The iPhone app's address for alerts goes into push_subs beside the browsers' ones, so everything that already looks
-- there (who gets an alert, which sleeping drivers may be offered a ride) works for the app without any other change.
create or replace function public.push_save_app(p_token text, p_lang text default 'en')
returns boolean language plpgsql security definer set search_path to 'public' as $function$
begin
  if auth.uid() is null then raise exception 'Log in first'; end if;
  if p_token is null or p_token !~ '^[0-9a-f]{64,200}$' then raise exception 'Bad notification address'; end if;
  insert into public.push_subs (user_id, endpoint, p256dh, auth, lang)
  values (auth.uid(), 'https://api.push.apple.com/3/device/' || p_token, '', '', case when p_lang = 'zh' then 'zh' else 'en' end)
  on conflict (endpoint) do update set user_id = excluded.user_id, lang = excluded.lang, seen_at = now();
  -- one person keeps at most six phones or browsers
  delete from public.push_subs where user_id = auth.uid() and id not in (select id from public.push_subs where user_id = auth.uid() order by seen_at desc limit 6);
  return true;
end $function$;
revoke all on function public.push_save_app(text, text) from public, anon;
grant execute on function public.push_save_app(text, text) to authenticated;
