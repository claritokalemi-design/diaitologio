-- Πύλη πελάτη (app.klaritakalemi.com/p) — τρέχει ΜΙΑ φορά στο Supabase → SQL Editor.
-- Ασφαλές να ξανατρέξει.

-- 1) Διαχειρίστρια = ο/οι λογαριασμοί που υπάρχουν ΣΗΜΕΡΑ (μόνο η Klarita).
create table if not exists public.portal_admins (uid uuid primary key references auth.users on delete cascade);
insert into public.portal_admins select id from auth.users
  where not exists (select 1 from public.portal_admins) on conflict do nothing;
alter table public.portal_admins enable row level security;

-- Διαχειρίστρια = στη λίστα ΚΑΙ συνδεδεμένη με σύνδεση δύο βημάτων (aal2). Χωρίς 2FA δεν βλέπει δεδομένα.
create or replace function public.is_admin() returns boolean language sql stable security definer set search_path = public, auth
as $$ select exists (select 1 from public.portal_admins where uid = auth.uid())
  and coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2' $$;

-- Τα υπάρχοντα δεδομένα του εργαλείου (docs, φωτογραφίες assets) μένουν μόνο για τη διαχειρίστρια.
drop policy if exists portal_admin_only on public.docs;
create policy portal_admin_only on public.docs as restrictive for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists portal_assets_admin_only on storage.objects;
create policy portal_assets_admin_only on storage.objects as restrictive for all to authenticated
  using (bucket_id <> 'assets' or public.is_admin()) with check (bucket_id <> 'assets' or public.is_admin());

-- 2) Προσκλήσεις: μόνο email με πρόσκληση μπορεί να φτιάξει λογαριασμό.
create table if not exists public.portal_invites (
  email text primary key check (email = lower(email)),
  client_id text not null,
  name text,
  created_at timestamptz not null default now()
);
alter table public.portal_invites enable row level security;
drop policy if exists adm on public.portal_invites;
create policy adm on public.portal_invites for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- 3) Πελάτες με λογαριασμό
create table if not exists public.portal_clients (
  uid uuid primary key references auth.users on delete cascade,
  client_id text not null unique,
  email text not null,
  name text,
  consent_at timestamptz,
  consent_version text,
  created_at timestamptz not null default now()
);
alter table public.portal_clients enable row level security;
drop policy if exists adm on public.portal_clients;
create policy adm on public.portal_clients for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists own_read on public.portal_clients;
create policy own_read on public.portal_clients for select to authenticated using (uid = auth.uid());

-- 2FA πελάτη: υποχρεωτική εκτός αν η Klarita την κλείσει στις ρυθμίσεις του (features.mfa = false).
create or replace function public.portal_mfa_required() returns boolean language plpgsql stable security definer set search_path = public
as $$ begin return coalesce((select (s.features ->> 'mfa')::boolean from public.portal_settings s
  join public.portal_clients c on c.client_id = s.client_id where c.uid = auth.uid()), true); end $$;
create or replace function public.portal_has_factor(u uuid) returns boolean language sql stable security definer set search_path = public, auth
as $$ select exists (select 1 from auth.mfa_factors f where f.user_id = u and f.status = 'verified') $$;
create or replace function public.portal_my_client() returns text language sql stable security definer set search_path = public, auth
as $$ select client_id from public.portal_clients where uid = auth.uid() and consent_at is not null
  and (coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
       or (not public.portal_has_factor(auth.uid()) and not public.portal_mfa_required())) $$;

create or replace function public.portal_consent(v text) returns void language sql security definer set search_path = public
as $$ update public.portal_clients set consent_at = now(), consent_version = v where uid = auth.uid() $$;

-- έλεγχος πριν δημιουργηθεί λογαριασμός + σύνδεση με τον φάκελο πελάτη
create or replace function public.portal_before_user() returns trigger language plpgsql security definer set search_path = public
as $$ begin
  if exists (select 1 from public.portal_admins) and not exists (select 1 from public.portal_invites where email = lower(new.email)) then
    raise exception 'no_invite';
  end if;
  return new;
end $$;
create or replace function public.portal_after_user() returns trigger language plpgsql security definer set search_path = public
as $$ declare i public.portal_invites; begin
  select * into i from public.portal_invites where email = lower(new.email);
  if found then
    delete from public.portal_clients where client_id = i.client_id;
    insert into public.portal_clients (uid, client_id, email, name) values (new.id, i.client_id, lower(new.email), i.name);
  end if;
  return new;
end $$;
drop trigger if exists portal_before_user on auth.users;
create trigger portal_before_user before insert on auth.users for each row execute function public.portal_before_user();
drop trigger if exists portal_after_user on auth.users;
create trigger portal_after_user after insert on auth.users for each row execute function public.portal_after_user();

-- 4) Δημοσιευμένα πλάνα (αντίγραφο του πλάνου τη στιγμή της δημοσίευσης)
create table if not exists public.portal_plans (
  id text primary key,
  client_id text not null,
  start date,
  data jsonb not null,
  published_at timestamptz not null default now()
);
create index if not exists portal_plans_client on public.portal_plans (client_id, start desc);
alter table public.portal_plans enable row level security;
drop policy if exists adm on public.portal_plans;
create policy adm on public.portal_plans for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists own_read on public.portal_plans;
create policy own_read on public.portal_plans for select to authenticated using (client_id = public.portal_my_client());

-- 5) Βιβλιοθήκη για «έφαγα κάτι άλλο» (τίτλοι συνταγών + τρόφιμα με θρεπτικά)
create table if not exists public.portal_library (
  id text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
alter table public.portal_library enable row level security;
drop policy if exists adm on public.portal_library;
create policy adm on public.portal_library for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists cli_read on public.portal_library;
create policy cli_read on public.portal_library for select to authenticated using (public.portal_my_client() is not null);

-- 5β) Τι βλέπει / καταγράφει κάθε πελάτης (το ορίζει η Klarita)
create table if not exists public.portal_settings (
  client_id text primary key,
  features jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);
alter table public.portal_settings enable row level security;
drop policy if exists adm on public.portal_settings;
create policy adm on public.portal_settings for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists own_read on public.portal_settings;
create policy own_read on public.portal_settings for select to authenticated using (client_id = public.portal_my_client());

-- 5γ) Ερωτηματολόγιο ιστορικού που συμπληρώνει ο πελάτης στο κινητό
create table if not exists public.portal_intake (
  client_id text primary key,
  data jsonb not null default '{}'::jsonb,
  submitted_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.portal_intake enable row level security;
drop policy if exists adm on public.portal_intake;
create policy adm on public.portal_intake for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists own_all on public.portal_intake;
create policy own_all on public.portal_intake for all to authenticated
  using (client_id = public.portal_my_client()) with check (client_id = public.portal_my_client());

-- 6) Καταγραφές πελάτη (γεύματα, νερό/πείνα/διάθεση, βάρος/περίμετροι, σημειώσεις)
create table if not exists public.portal_logs (
  uid uuid not null default auth.uid() references auth.users on delete cascade,
  day date not null,
  kind text not null,
  key text not null default '',
  data jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (uid, day, kind, key)
);
alter table public.portal_logs drop constraint if exists portal_logs_kind_check;
alter table public.portal_logs add constraint portal_logs_kind_check check (kind in ('meal','day','body','cbt'));
alter table public.portal_logs enable row level security;
drop policy if exists adm_read on public.portal_logs;
create policy adm_read on public.portal_logs for select to authenticated using (public.is_admin());
drop policy if exists own_all on public.portal_logs;
create policy own_all on public.portal_logs for all to authenticated
  using (uid = auth.uid() and public.portal_my_client() is not null)
  with check (uid = auth.uid() and public.portal_my_client() is not null);

-- 7) Αρχεία πύλης: ιδιωτικός κάδος «portal».
--    <uid πελάτη>/…  = φωτογραφίες που ανεβάζει ο πελάτης
--    c/<client_id>/… = ό,τι δημοσιεύει η Klarita (φωτογραφίες συνταγών, PDF πλάνου) — μόνο ανάγνωση για τον πελάτη
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('portal', 'portal', false, 20971520, array['image/jpeg','image/png','image/webp','application/pdf'])
  on conflict (id) do update set file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
create or replace function public.portal_can_read(name text) returns boolean language sql stable security definer set search_path = public
as $$ select public.is_admin() or (public.portal_my_client() is not null and (
  (storage.foldername(name))[1] = auth.uid()::text or
  ((storage.foldername(name))[1] = 'c' and (storage.foldername(name))[2] = public.portal_my_client()))) $$;
create or replace function public.portal_can_write(name text) returns boolean language sql stable security definer set search_path = public
as $$ select public.is_admin() or (public.portal_my_client() is not null and (storage.foldername(name))[1] = auth.uid()::text) $$;
drop policy if exists portal_adm on storage.objects;
drop policy if exists portal_own on storage.objects;
drop policy if exists portal_restrict on storage.objects;
drop policy if exists portal_sel on storage.objects;
drop policy if exists portal_ins on storage.objects;
drop policy if exists portal_upd on storage.objects;
drop policy if exists portal_del on storage.objects;
create policy portal_sel on storage.objects for select to authenticated using (bucket_id = 'portal' and public.portal_can_read(name));
create policy portal_ins on storage.objects for insert to authenticated with check (bucket_id = 'portal' and public.portal_can_write(name));
create policy portal_upd on storage.objects for update to authenticated using (bucket_id = 'portal' and public.portal_can_write(name)) with check (bucket_id = 'portal' and public.portal_can_write(name));
create policy portal_del on storage.objects for delete to authenticated using (bucket_id = 'portal' and public.portal_can_write(name));
-- ισχύει ακόμη κι αν υπάρχουν παλιότερες γενικές πολιτικές στο storage
drop policy if exists portal_r_sel on storage.objects;
drop policy if exists portal_r_ins on storage.objects;
drop policy if exists portal_r_upd on storage.objects;
drop policy if exists portal_r_del on storage.objects;
create policy portal_r_sel on storage.objects as restrictive for select to authenticated using (bucket_id <> 'portal' or public.portal_can_read(name));
create policy portal_r_ins on storage.objects as restrictive for insert to authenticated with check (bucket_id <> 'portal' or public.portal_can_write(name));
create policy portal_r_upd on storage.objects as restrictive for update to authenticated using (bucket_id <> 'portal' or public.portal_can_write(name)) with check (bucket_id <> 'portal' or public.portal_can_write(name));
create policy portal_r_del on storage.objects as restrictive for delete to authenticated using (bucket_id <> 'portal' or public.portal_can_write(name));

-- 8) Διαγραφή λογαριασμού (ο πελάτης για τον εαυτό του, ή η διαχειρίστρια για πελάτη)
create or replace function public.portal_delete_me() returns void language plpgsql security definer set search_path = public
as $$ begin
  if public.is_admin() then raise exception 'admin'; end if;
  delete from public.portal_invites where email = (select email from public.portal_clients where uid = auth.uid());
  delete from public.portal_plans where client_id = (select client_id from public.portal_clients where uid = auth.uid());
  delete from public.portal_intake where client_id = (select client_id from public.portal_clients where uid = auth.uid());
  delete from auth.users where id = auth.uid();
end $$;
create or replace function public.portal_delete_client(cid text) returns void language plpgsql security definer set search_path = public
as $$ declare u uuid; begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  select uid into u from public.portal_clients where client_id = cid;
  delete from public.portal_invites where client_id = cid;
  delete from public.portal_plans where client_id = cid;
  delete from public.portal_settings where client_id = cid;
  delete from public.portal_intake where client_id = cid;
  if u is not null and not exists (select 1 from public.portal_admins where uid = u) then delete from auth.users where id = u; end if;
end $$;
-- κατάσταση 2FA πελατών και επαναφορά (χαμένο κινητό) — μόνο η διαχειρίστρια
create or replace function public.portal_client_mfa(cid text) returns boolean language sql stable security definer set search_path = public, auth
as $$ select case when public.is_admin() then public.portal_has_factor((select uid from public.portal_clients where client_id = cid)) end $$;
create or replace function public.portal_reset_mfa(cid text) returns void language plpgsql security definer set search_path = public, auth
as $$ begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  delete from auth.mfa_factors where user_id = (select uid from public.portal_clients where client_id = cid)
    and user_id not in (select uid from public.portal_admins);
end $$;
revoke execute on function public.portal_reset_mfa(text) from anon;
revoke execute on function public.portal_client_mfa(text) from anon;
revoke execute on function public.portal_has_factor(uuid) from public, anon, authenticated;
revoke execute on function public.portal_delete_me() from anon;
revoke execute on function public.portal_delete_client(text) from anon;
revoke execute on function public.portal_consent(text) from anon;

-- Μοναδικός σύνδεσμος πρόσκλησης (μίας χρήσης) για κάθε πελάτη
alter table public.portal_invites add column if not exists token text;
update public.portal_invites set token = replace(gen_random_uuid()::text, '-', '') where token is null;
create unique index if not exists portal_invites_token_key on public.portal_invites (token);

create or replace function public.portal_before_user() returns trigger language plpgsql security definer set search_path = public
as $$ begin
  if exists (select 1 from public.portal_admins) and not exists (
    select 1 from public.portal_invites
    where email = lower(new.email)
      and token is not null and length(token) >= 32
      and token = new.raw_user_meta_data ->> 'invite'
  ) then
    raise exception 'no_invite';
  end if;
  return new;
end $$;

create or replace function public.portal_after_user() returns trigger language plpgsql security definer set search_path = public
as $$ declare i public.portal_invites; begin
  select * into i from public.portal_invites where email = lower(new.email);
  if found then
    delete from public.portal_clients where client_id = i.client_id;
    insert into public.portal_clients (uid, client_id, email, name) values (new.id, i.client_id, lower(new.email), i.name);
    update public.portal_invites set token = null where email = lower(new.email);
  end if;
  return new;
end $$;

-- Πρόσκληση για email που έχει ήδη λογαριασμό: σύνδεση του λογαριασμού με τον φάκελο
-- (μόνο με τον σωστό σύνδεσμο πρόσκλησης και μόνο για το ίδιο email)
create or replace function public.portal_claim_invite(t text) returns boolean language plpgsql security definer set search_path = public, auth
as $$ declare i public.portal_invites; em text; begin
  if auth.uid() is null or t is null or length(t) < 32 then return false; end if;
  if exists (select 1 from public.portal_admins where uid = auth.uid()) then return false; end if;
  select lower(email) into em from auth.users where id = auth.uid();
  select * into i from public.portal_invites where token = t and email = em;
  if not found then return false; end if;
  delete from public.portal_clients where client_id = i.client_id or uid = auth.uid();
  insert into public.portal_clients (uid, client_id, email, name) values (auth.uid(), i.client_id, em, i.name);
  update public.portal_invites set token = null where email = em;
  return true;
end $$;
revoke execute on function public.portal_claim_invite(text) from public, anon;
grant execute on function public.portal_claim_invite(text) to authenticated;

-- 9) Μηνύματα (chat) πελάτη ↔ Klarita
create table if not exists public.portal_messages (
  id bigint generated always as identity primary key,
  client_id text not null,
  from_admin boolean not null default false,
  body text not null default '' check (length(body) <= 4000),
  photo text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists portal_messages_client on public.portal_messages (client_id, created_at);
alter table public.portal_messages enable row level security;
drop policy if exists adm on public.portal_messages;
create policy adm on public.portal_messages for all to authenticated using (public.is_admin()) with check (public.is_admin());
drop policy if exists own_read on public.portal_messages;
create policy own_read on public.portal_messages for select to authenticated using (client_id = public.portal_my_client());
drop policy if exists own_ins on public.portal_messages;
create policy own_ins on public.portal_messages for insert to authenticated with check (
  client_id = public.portal_my_client() and from_admin = false and read_at is null
  and coalesce((select (s.features ->> 'chat')::boolean from public.portal_settings s where s.client_id = public.portal_my_client()), true));
-- ο πελάτης σημειώνει ως διαβασμένα τα μηνύματα της Klarita (μόνο αυτό)
create or replace function public.portal_mark_read() returns void language sql security definer set search_path = public
as $$ update public.portal_messages set read_at = now() where client_id = public.portal_my_client() and from_admin and read_at is null $$;
revoke execute on function public.portal_mark_read() from public, anon;
grant execute on function public.portal_mark_read() to authenticated;

-- Ειδοποίηση στο Gmail (Google Apps Script): μόνο όνομα + πλήθος αδιάβαστων, ποτέ το κείμενο. Ανοίγει μόνο με μυστικό κλειδί.
create table if not exists public.portal_secrets (k text primary key, v text not null);
alter table public.portal_secrets enable row level security;
insert into public.portal_secrets values ('digest', replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '')) on conflict (k) do nothing;
create or replace function public.portal_unread_digest(secret text) returns table (name text, unread int, newest timestamptz)
language plpgsql stable security definer set search_path = public
as $$ begin
  if secret is null or secret <> (select v from public.portal_secrets where k = 'digest') then raise exception 'forbidden'; end if;
  return query select coalesce(c.name, m.client_id), count(*)::int, max(m.created_at)
    from public.portal_messages m left join public.portal_clients c on c.client_id = m.client_id
    where not m.from_admin and m.read_at is null group by 1;
end $$;
revoke execute on function public.portal_unread_digest(text) from public;
grant execute on function public.portal_unread_digest(text) to anon;
-- διαγραφή λογαριασμού / φακέλου σβήνει και τα μηνύματα
create or replace function public.portal_delete_me() returns void language plpgsql security definer set search_path = public
as $$ begin
  if public.is_admin() then raise exception 'admin'; end if;
  delete from public.portal_messages where client_id = (select client_id from public.portal_clients where uid = auth.uid());
  delete from public.portal_invites where email = (select email from public.portal_clients where uid = auth.uid());
  delete from public.portal_plans where client_id = (select client_id from public.portal_clients where uid = auth.uid());
  delete from public.portal_intake where client_id = (select client_id from public.portal_clients where uid = auth.uid());
  delete from auth.users where id = auth.uid();
end $$;
create or replace function public.portal_delete_client(cid text) returns void language plpgsql security definer set search_path = public
as $$ declare u uuid; begin
  if not public.is_admin() then raise exception 'forbidden'; end if;
  select uid into u from public.portal_clients where client_id = cid;
  delete from public.portal_messages where client_id = cid;
  delete from public.portal_invites where client_id = cid;
  delete from public.portal_plans where client_id = cid;
  delete from public.portal_settings where client_id = cid;
  delete from public.portal_intake where client_id = cid;
  if u is not null and not exists (select 1 from public.portal_admins where uid = u) then delete from auth.users where id = u; end if;
end $$;
-- το μυστικό κλειδί για το Apps Script (αντέγραψέ το):
select v as "Μυστικό κλειδί για το Apps Script" from public.portal_secrets where k = 'digest';
