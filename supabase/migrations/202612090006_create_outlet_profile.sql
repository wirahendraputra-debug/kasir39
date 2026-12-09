create table if not exists public.outlet_profile (
  id integer primary key default 1 check (id = 1),
  name text not null default 'Kasir Warung',
  address text not null default '',
  phone text not null default '',
  logo_url text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.outlet_profile enable row level security;

revoke all on table public.outlet_profile from anon;
grant select, insert, update on table public.outlet_profile to authenticated;

create policy "outlet_profile_select_authenticated"
  on public.outlet_profile
  for select
  to authenticated
  using (true);

create policy "outlet_profile_insert_authenticated"
  on public.outlet_profile
  for insert
  to authenticated
  with check (true);

create policy "outlet_profile_update_authenticated"
  on public.outlet_profile
  for update
  to authenticated
  using (true)
  with check (true);

insert into public.outlet_profile (id, name, address, phone, logo_url)
values (1, 'Kasir Warung', '', '', '')
on conflict (id) do nothing;

