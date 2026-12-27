-- Lineup database. Paste all of this into Supabase > SQL Editor > New query, then Run.
-- Safe to run again: it never deletes anything.
-- The tables live in a private schema. The website can only call the lu_ functions at the bottom,
-- and each one checks who is asking first.

create schema if not exists lineup;
revoke all on schema lineup from public;

create table if not exists lineup.crews(
  id uuid primary key default gen_random_uuid(), name text not null, code text not null unique,
  admin uuid, rev bigint not null default 1, made timestamptz not null default now());
create table if not exists lineup.members(
  id uuid primary key default gen_random_uuid(), crew uuid not null references lineup.crews on delete cascade,
  name text not null, name_key text not null, token bytea not null unique, saved jsonb not null default '{"cuts":[],"barbers":[]}',
  made timestamptz not null default now(), unique(crew,name_key));
create table if not exists lineup.photos(
  id uuid primary key default gen_random_uuid(), crew uuid not null references lineup.crews on delete cascade,
  owner uuid not null references lineup.members on delete cascade, data text not null, made timestamptz not null default now());
create table if not exists lineup.cuts(
  id uuid primary key, crew uuid not null references lineup.crews on delete cascade, owner uuid not null references lineup.members on delete cascade,
  body jsonb not null, self jsonb not null, b uuid not null, a uuid not null, open boolean not null default false, made timestamptz not null default now());
create table if not exists lineup.votes(
  id uuid primary key default gen_random_uuid(), cut uuid not null references lineup.cuts on delete cascade,
  member uuid not null references lineup.members on delete cascade, idea numeric not null, exec numeric not null,
  prompt text not null default '', roast text not null default '', made timestamptz not null default now(), unique(cut,member));
create table if not exists lineup.plans(
  id uuid primary key, crew uuid not null references lineup.crews on delete cascade, owner uuid not null references lineup.members on delete cascade,
  body jsonb not null, opts text[] not null, b uuid not null, made timestamptz not null default now());
create table if not exists lineup.picks(
  plan uuid not null references lineup.plans on delete cascade, member uuid not null references lineup.members on delete cascade,
  opt text not null, primary key(plan,member));
create index if not exists cuts_crew on lineup.cuts(crew); create index if not exists plans_crew on lineup.plans(crew);
create index if not exists photos_crew on lineup.photos(crew); create index if not exists photos_owner on lineup.photos(owner);
create index if not exists cuts_owner on lineup.cuts(owner); create index if not exists plans_owner on lineup.plans(owner);
create index if not exists votes_member on lineup.votes(member); create index if not exists picks_member on lineup.picks(member);
alter table lineup.crews enable row level security; alter table lineup.members enable row level security;
alter table lineup.photos enable row level security; alter table lineup.cuts enable row level security;
alter table lineup.votes enable row level security; alter table lineup.plans enable row level security;
alter table lineup.picks enable row level security;

-- helpers
create or replace function lineup.me(t text) returns lineup.members language plpgsql stable set search_path='' as $$
declare m lineup.members; begin
  select * into m from lineup.members where token=sha256(convert_to(coalesce(t,''),'UTF8'));
  if m.id is null then raise exception 'signed_out'; end if; return m; end $$;
create or replace function lineup.touch(c uuid) returns void language sql set search_path='' as $$ update lineup.crews set rev=rev+1 where id=c $$;
create or replace function lineup.secret() returns text language sql volatile set search_path='' as $$
  select replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','') $$;
create or replace function lineup.newcode() returns text language plpgsql volatile set search_path='' as $$
declare a text:='ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; r bytea; o text:=''; begin
  r:=substring(uuid_send(gen_random_uuid()) from 1 for 4)||substring(uuid_send(gen_random_uuid()) from 1 for 4);
  for i in 0..7 loop o:=o||substr(a,1+get_byte(r,i)%32,1); end loop; return o; end $$;
create or replace function lineup.cleanname(n text) returns text language plpgsql immutable set search_path='' as $$
declare v text:=btrim(regexp_replace(coalesce(n,''),'\s+',' ','g')); begin
  if length(v) not between 1 and 30 then raise exception 'bad_name'; end if; return v; end $$;
create or replace function lineup.isopen(c lineup.cuts) returns boolean language sql stable set search_path='' as $$
  select c.open or (select count(*) from lineup.votes v where v.cut=c.id)>=3 $$;
create or replace function lineup.score(v jsonb,k text) returns numeric language plpgsql immutable set search_path='' as $$
declare n numeric; begin n:=round((v->>k)::numeric,1); if n is null or n<0 or n>10 then raise exception 'bad_score'; end if; return n;
  exception when invalid_text_representation then raise exception 'bad_score'; end $$;
create or replace function lineup.ownphoto(m lineup.members,p uuid) returns void language plpgsql stable set search_path='' as $$ begin
  if not exists(select 1 from lineup.photos where id=p and owner=m.id) then raise exception 'no_photo'; end if; end $$;
create or replace function lineup.addmember(c uuid,n text,out id uuid,out token text) language plpgsql set search_path='' as $$
declare v text:=lineup.cleanname(n); begin
  if (select count(*) from lineup.members where crew=c)>=60 then raise exception 'crew_full'; end if;
  token:=lineup.secret();
  begin insert into lineup.members(crew,name,name_key,token) values(c,v,lower(v),sha256(convert_to(token,'UTF8'))) returning members.id into id;
  exception when unique_violation then raise exception 'name_taken'; end; end $$;

-- signing in
create or replace function public.lu_create(p_crew text,p_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare c uuid; r record; begin
  if (select count(*) from lineup.crews)>=300 then raise exception 'full'; end if;
  insert into lineup.crews(name,code) values(lineup.cleanname(p_crew),lineup.newcode()) returning id into c;
  select * into r from lineup.addmember(c,p_name); update lineup.crews set admin=r.id where id=c;
  return jsonb_build_object('token',r.token); end $$;
create or replace function public.lu_join(p_code text,p_name text) returns jsonb language plpgsql security definer set search_path='' as $$
declare c uuid; r record; begin
  select id into c from lineup.crews where code=upper(regexp_replace(coalesce(p_code,''),'[^A-Za-z0-9]','','g'));
  if c is null then raise exception 'bad_code'; end if;
  select * into r from lineup.addmember(c,p_name); perform lineup.touch(c);
  return jsonb_build_object('token',r.token); end $$;
create or replace function public.lu_rename(p_token text,p_name text) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); v text:=lineup.cleanname(p_name); begin
  begin update lineup.members set name=v,name_key=lower(v) where id=m.id; exception when unique_violation then raise exception 'name_taken'; end;
  perform lineup.touch(m.crew); end $$;
create or replace function public.lu_remove(p_token text,p_member uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); ad uuid; begin
  select admin into ad from lineup.crews where id=m.crew for update;
  if p_member<>m.id and ad<>m.id then raise exception 'not_yours'; end if;
  delete from lineup.members where id=p_member and crew=m.crew;
  if not exists(select 1 from lineup.members where crew=m.crew) then delete from lineup.crews where id=m.crew;
  else if ad=p_member then update lineup.crews set admin=(select id from lineup.members where crew=m.crew order by made limit 1) where id=m.crew; end if;
    perform lineup.touch(m.crew); end if; end $$;
create or replace function public.lu_newcode(p_token text) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); begin
  update lineup.crews set code=lineup.newcode(),rev=rev+1 where id=m.crew and admin=m.id; if not found then raise exception 'not_yours'; end if; end $$;

-- everything one person is allowed to see. Sealed scores and roasts are left out here, not just hidden on screen.
create or replace function public.lu_state(p_token text,p_rev bigint default 0) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); g lineup.crews; begin
  select * into g from lineup.crews where id=m.crew;
  if g.rev=p_rev then return jsonb_build_object('same',true); end if;
  return jsonb_build_object('rev',g.rev,'me',jsonb_build_object('id',m.id,'name',m.name,'admin',g.admin=m.id),
   'crew',jsonb_build_object('name',g.name,'code',g.code),'saved',m.saved,
   'members',(select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'name',x.name,'admin',x.id=g.admin) order by x.made),'[]') from lineup.members x where x.crew=m.crew),
   'cuts',(select coalesce(jsonb_agg(c.body||jsonb_build_object('id',c.id,'who',o.name,'b',c.b,'a',c.a,'open',c.open,'at',floor(extract(epoch from c.made)*1000),
      'self',case when c.owner=m.id or lineup.isopen(c) then c.self end)),'[]') from lineup.cuts c join lineup.members o on o.id=c.owner where c.crew=m.crew),
   'votes',(select coalesce(jsonb_agg(case when lineup.isopen(c) or v.member=m.id
      then jsonb_build_object('uid',v.id,'cut',v.cut,'who',o.name,'idea',v.idea,'exec',v.exec,'prompt',v.prompt,'roast',v.roast,'at',floor(extract(epoch from v.made)*1000))
      else jsonb_build_object('uid',v.id,'cut',v.cut,'who',o.name,'idea',0,'exec',0,'at',floor(extract(epoch from v.made)*1000)) end),'[]')
      from lineup.votes v join lineup.cuts c on c.id=v.cut join lineup.members o on o.id=v.member where c.crew=m.crew),
   'plans',(select coalesce(jsonb_agg(p.body||jsonb_build_object('id',p.id,'who',o.name,'b',p.b,'opts',p.opts,'at',floor(extract(epoch from p.made)*1000))),'[]')
      from lineup.plans p join lineup.members o on o.id=p.owner where p.crew=m.crew),
   'picks',(select coalesce(jsonb_agg(jsonb_build_object('plan',k.plan,'who',o.name,'opt',k.opt)),'[]')
      from lineup.picks k join lineup.plans p on p.id=k.plan join lineup.members o on o.id=k.member where p.crew=m.crew)); end $$;

-- photos
create or replace function public.lu_photo(p_token text,p_id uuid) returns text language plpgsql stable security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); d text; begin
  select data into d from lineup.photos where id=p_id and crew=m.crew; if d is null then raise exception 'no_photo'; end if; return d; end $$;
create or replace function public.lu_put_photo(p_token text,p_data text) returns uuid language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); i uuid; begin
  if p_data is null or length(p_data)>1400000 or p_data !~ '^/9j/[A-Za-z0-9+/]+=*$' then raise exception 'too_large'; end if;
  if (select count(*) from lineup.photos where owner=m.id)>=200 or pg_database_size(current_database())>440000000 then raise exception 'full'; end if;
  insert into lineup.photos(crew,owner,data) values(m.crew,m.id,p_data) returning id into i; return i; end $$;
create or replace function public.lu_drop_photo(p_token text,p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); begin
  delete from lineup.photos p where p.id=p_id and p.owner=m.id and not exists(select 1 from lineup.cuts c where p_id in(c.a,c.b)) and not exists(select 1 from lineup.plans q where q.b=p_id); end $$;

-- cuts and votes
create or replace function public.lu_post_cut(p_token text,p_id uuid,p_body jsonb,p_self jsonb,p_b uuid,p_a uuid,p_plan uuid default null) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); d date; pr numeric; t text; pb uuid; begin
  perform lineup.ownphoto(m,p_b); perform lineup.ownphoto(m,p_a);
  begin d:=(p_body->>'date')::date; pr:=nullif(p_body->>'price','')::numeric; exception when others then raise exception 'bad_cut'; end;
  if d is null or d>current_date+1 or pr<0 or pr>9999 or coalesce(p_body->>'heat','') not in('nice','honest','cooked') then raise exception 'bad_cut'; end if;
  select b into pb from lineup.plans where id=p_plan and owner=m.id;
  if pb is not null then
    with n as(select opt,count(*) c from lineup.picks where plan=p_plan group by opt) select case when count(*)=1 then min(opt) end into t from n where c=(select max(c) from n); end if;
  insert into lineup.cuts(id,crew,owner,body,self,b,a) values(p_id,m.crew,m.id,jsonb_strip_nulls(jsonb_build_object(
    'style',left(p_body->>'style',30),'hair',left(p_body->>'hair',20),'barber',left(coalesce(p_body->>'barber',''),40),'place',left(coalesce(p_body->>'place',''),50),
    'ask',left(coalesce(p_body->>'ask',''),200),'heat',p_body->>'heat','angle',left(coalesce(p_body->>'angle','f'),1),'date',to_char(d,'YYYY-MM-DD'),'told',t))||jsonb_build_object('price',pr),
    jsonb_build_object('idea',lineup.score(p_self,'idea'),'exec',lineup.score(p_self,'exec')),p_b,p_a);
  if pb is not null then delete from lineup.plans where id=p_plan; delete from lineup.photos where id=pb and pb not in(p_b,p_a); end if;
  perform lineup.touch(m.crew); end $$;
create or replace function public.lu_vote(p_token text,p_cut uuid,p_score jsonb,p_prompt text,p_roast text) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); c lineup.cuts; begin
  select * into c from lineup.cuts where id=p_cut and crew=m.crew; if c.id is null then raise exception 'gone'; end if;
  if c.owner=m.id then raise exception 'own_cut'; end if;
  insert into lineup.votes(cut,member,idea,exec,prompt,roast) values(p_cut,m.id,lineup.score(p_score,'idea'),lineup.score(p_score,'exec'),left(coalesce(p_prompt,''),160),left(coalesce(p_roast,''),120))
    on conflict(cut,member) do update set idea=excluded.idea,exec=excluded.exec,prompt=excluded.prompt,roast=excluded.roast;
  perform lineup.touch(m.crew); end $$;
create or replace function public.lu_open(p_token text,p_cut uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); begin
  update lineup.cuts set open=true where id=p_cut and owner=m.id; if not found then raise exception 'not_yours'; end if; perform lineup.touch(m.crew); end $$;
create or replace function public.lu_unroast(p_token text,p_vote uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); begin
  update lineup.votes v set roast='',prompt='' from lineup.cuts c,lineup.crews g where v.id=p_vote and c.id=v.cut and g.id=c.crew and c.crew=m.crew and m.id in(v.member,c.owner,g.admin);
  if not found then raise exception 'not_yours'; end if; perform lineup.touch(m.crew); end $$;
create or replace function public.lu_delete_cut(p_token text,p_cut uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); c lineup.cuts; begin
  select x.* into c from lineup.cuts x join lineup.crews g on g.id=x.crew where x.id=p_cut and x.crew=m.crew and m.id in(x.owner,g.admin);
  if c.id is null then raise exception 'not_yours'; end if;
  delete from lineup.cuts where id=c.id; delete from lineup.photos where id in(c.a,c.b); perform lineup.touch(m.crew); end $$;

-- before the cut
create or replace function public.lu_plan(p_token text,p_id uuid,p_body jsonb,p_opts text[],p_b uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); o text[]; begin
  perform lineup.ownphoto(m,p_b); select array_agg(distinct left(x,30)) into o from unnest(p_opts) x where btrim(x)<>'';
  if coalesce(cardinality(o),0) not between 2 and 4 then raise exception 'bad_plan'; end if;
  insert into lineup.plans(id,crew,owner,body,opts,b) values(p_id,m.crew,m.id,jsonb_build_object('hair',left(coalesce(p_body->>'hair',''),20),'ask',left(coalesce(p_body->>'ask',''),140),
    'angle',left(coalesce(p_body->>'angle','f'),1),'date',to_char(coalesce(case when p_body->>'date'~'^\d{4}-\d\d-\d\d$' then p_body->>'date' end,current_date::text)::date,'YYYY-MM-DD')),o,p_b);
  perform lineup.touch(m.crew); end $$;
create or replace function public.lu_pick(p_token text,p_plan uuid,p_opt text) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); p lineup.plans; begin
  select * into p from lineup.plans where id=p_plan and crew=m.crew; if p.id is null or not p_opt=any(p.opts) then raise exception 'gone'; end if;
  if p.owner=m.id then raise exception 'own_cut'; end if;
  insert into lineup.picks values(p_plan,m.id,p_opt) on conflict(plan,member) do update set opt=excluded.opt; perform lineup.touch(m.crew); end $$;
create or replace function public.lu_delete_plan(p_token text,p_plan uuid) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); ph uuid; begin
  delete from lineup.plans p using lineup.crews g where p.id=p_plan and p.crew=m.crew and g.id=p.crew and m.id in(p.owner,g.admin) returning p.b into ph;
  if ph is not null then delete from lineup.photos where id=ph; perform lineup.touch(m.crew); end if; end $$;
create or replace function public.lu_save(p_token text,p_saved jsonb) returns void language plpgsql security definer set search_path='' as $$
declare m lineup.members:=lineup.me(p_token); begin
  if jsonb_typeof(p_saved)<>'object' or length(p_saved::text)>20000 then raise exception 'too_large'; end if;
  update lineup.members set saved=jsonb_build_object('cuts',coalesce(p_saved->'cuts','[]'),'barbers',coalesce(p_saved->'barbers','[]')) where id=m.id; end $$;

-- the website's public key may call these and nothing else
revoke all on all tables in schema lineup from public,anon,authenticated;
revoke execute on all functions in schema lineup from public,anon,authenticated;
do $$ declare f record; begin for f in select p.oid::regprocedure n from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='public' and p.proname like 'lu\_%' loop
  execute format('revoke execute on function %s from public',f.n); execute format('grant execute on function %s to anon,authenticated',f.n); end loop; end $$;
notify pgrst,'reload schema';
