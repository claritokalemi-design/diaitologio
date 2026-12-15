-- Ειδοποιήσεις στο κινητό του πελάτη (Web Push). Τρέχει ΜΙΑ φορά στο Supabase → SQL Editor. Ασφαλές να ξανατρέξει.
create extension if not exists pg_net;

-- 1) Τα κινητά που δέχονται ειδοποιήσεις (ένα «συνδρομητικό» ανά συσκευή)
create table if not exists public.portal_push (
  endpoint text primary key,
  uid uuid not null references auth.users on delete cascade,
  sub jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.portal_push enable row level security;
drop policy if exists own_read on public.portal_push;
create policy own_read on public.portal_push for select to authenticated using (uid = auth.uid());

create or replace function public.portal_push_save(s jsonb) returns boolean language plpgsql security definer set search_path = public
as $$ begin
  if auth.uid() is null or public.portal_my_client() is null or coalesce(s ->> 'endpoint', '') !~ '^https://' then return false; end if;
  delete from public.portal_push where endpoint = s ->> 'endpoint';
  insert into public.portal_push (endpoint, uid, sub) values (s ->> 'endpoint', auth.uid(), s);
  return true;
end $$;
create or replace function public.portal_push_drop(e text) returns void language sql security definer set search_path = public
as $$ delete from public.portal_push where endpoint = e and uid = auth.uid() $$;
revoke execute on function public.portal_push_save(jsonb) from public, anon;
revoke execute on function public.portal_push_drop(text) from public, anon;
grant execute on function public.portal_push_save(jsonb) to authenticated;
grant execute on function public.portal_push_drop(text) to authenticated;

-- 2) Μυστικό ανάμεσα στη βάση και στη λειτουργία «push»
insert into public.portal_secrets values ('push', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')) on conflict (k) do nothing;

-- 3) Όταν η Κλαρίτα στέλνει μήνυμα → ειδοποίηση (χωρίς το κείμενο)
create or replace function public.portal_push_notify() returns trigger language plpgsql security definer set search_path = public, extensions
as $$ begin
  if new.from_admin then
    perform net.http_post(
      url := 'https://wzrrohbdghzodolllzfa.supabase.co/functions/v1/push',
      body := jsonb_build_object('client_id', new.client_id),
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', (select v from public.portal_secrets where k = 'push'))
    );
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists portal_push_notify on public.portal_messages;
create trigger portal_push_notify after insert on public.portal_messages for each row execute function public.portal_push_notify();
