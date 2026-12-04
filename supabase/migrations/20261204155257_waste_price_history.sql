create schema zayeat_price_history;
revoke all on schema zayeat_price_history from public,anon,authenticated;
grant usage on schema zayeat_price_history to anon,authenticated;
create table zayeat_price_history.entries(
 id bigint generated always as identity primary key,
 source text not null check(source in ('daily','product')),
 source_id uuid not null,
 item_name text not null,
 price_text text,
 numeric_price numeric,
 event text not null check(event in ('initial','published','changed','removed')),
 recorded_at timestamptz not null default clock_timestamp()
);
create index entries_item_time_idx on zayeat_price_history.entries(source,source_id,recorded_at desc,id desc);
create index entries_time_idx on zayeat_price_history.entries(recorded_at desc,id desc);
alter table zayeat_price_history.entries enable row level security;
revoke all on zayeat_price_history.entries from public,anon,authenticated;
create function zayeat_price_history.parse_price(p_text text) returns numeric language plpgsql immutable set search_path='' as $$
declare t text:=trim(translate(p_text,'۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩','01234567890123456789'));
begin
 if t is null or length(t)>80 then return null;end if;
 if t~'^[0-9]+([.][0-9]+)?$' then return t::numeric;end if;
 if t~'^[0-9]{1,3}([,/٬][0-9]{3})+([.][0-9]+)?$' then return translate(t,',/٬','')::numeric;end if;
 return null;
end $$;
create function zayeat_price_history.log_daily() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if tg_op='DELETE' then insert into zayeat_price_history.entries(source,source_id,item_name,price_text,numeric_price,event) values('daily',old.id,old.name,old.price_per_kg::text,old.price_per_kg,'removed');return old;end if;
 if tg_op='UPDATE' and new.price_per_kg is not distinct from old.price_per_kg then return new;end if;
 insert into zayeat_price_history.entries(source,source_id,item_name,price_text,numeric_price,event) values('daily',new.id,new.name,new.price_per_kg::text,new.price_per_kg,case when tg_op='INSERT' then 'published' else 'changed' end);
 return new;
end $$;
create function zayeat_price_history.log_product() returns trigger language plpgsql security definer set search_path='' as $$
declare before_public boolean:=false;after_public boolean:=false;event_name text;
begin
 if tg_op<>'INSERT' then before_public:=old.placement='products' and old.is_published;end if;
 if tg_op<>'DELETE' then after_public:=new.placement='products' and new.is_published;end if;
 if before_public and not after_public then
  insert into zayeat_price_history.entries(source,source_id,item_name,price_text,numeric_price,event) values('product',old.id,left(coalesce(nullif(old.caption,''),old.original_name),200),old.price,zayeat_price_history.parse_price(old.price),'removed');
 elsif after_public then
  if not before_public then event_name:='published';
  elsif new.price is distinct from old.price then event_name:='changed';
  else return new;end if;
  insert into zayeat_price_history.entries(source,source_id,item_name,price_text,numeric_price,event) values('product',new.id,left(coalesce(nullif(new.caption,''),new.original_name),200),new.price,zayeat_price_history.parse_price(new.price),event_name);
 end if;
 if tg_op='DELETE' then return old;else return new;end if;
end $$;
create trigger waste_price_history after insert or update of price_per_kg or delete on public.waste_prices for each row execute function zayeat_price_history.log_daily();
create trigger site_product_price_history after insert or update of price,is_published,placement or delete on public.site_files for each row execute function zayeat_price_history.log_product();
-- Snapshot only what is known at migration time; never invent prior historical dates.
insert into zayeat_price_history.entries(source,source_id,item_name,price_text,numeric_price,event)
select 'daily',id,name,price_per_kg::text,price_per_kg,'initial' from public.waste_prices
union all select 'product',id,left(coalesce(nullif(caption,''),original_name),200),price,zayeat_price_history.parse_price(price),'initial' from public.site_files where placement='products' and is_published;
create function zayeat_price_history.catalog() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(to_jsonb(x) order by x.item_name,x.source),'[]'::jsonb) from (
 select 'daily'::text as source,id as source_id,name as item_name from public.waste_prices
 union all select 'product',id,left(coalesce(nullif(caption,''),original_name),200) from public.site_files where placement='products' and is_published
 )x;
$$;
create function zayeat_price_history.history(p_source text,p_source_id uuid,p_limit integer default 100) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not ((p_source='daily' and exists(select 1 from public.waste_prices where id=p_source_id)) or (p_source='product' and exists(select 1 from public.site_files where id=p_source_id and placement='products' and is_published))) then return '[]'::jsonb;end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.recorded_at desc,x.id desc),'[]'::jsonb) into result from(
 select id,price_text,numeric_price,event,recorded_at from zayeat_price_history.entries where source=p_source and source_id=p_source_id and event<>'removed' order by recorded_at desc,id desc limit least(200,greatest(1,coalesce(p_limit,100)))
 )x;
 return result;
end $$;
create function zayeat_price_history.admin_history(p_limit integer default 100) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not (private.has_admin_permission('goods') or private.has_admin_permission('upload')) then raise exception 'Price archive access denied' using errcode='42501';end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.recorded_at desc,x.id desc),'[]'::jsonb) into result from(select * from zayeat_price_history.entries order by recorded_at desc,id desc limit least(200,greatest(1,coalesce(p_limit,100))))x;
 return result;
end $$;
revoke all on all functions in schema zayeat_price_history from public,anon,authenticated;
grant execute on function zayeat_price_history.catalog(),zayeat_price_history.history(text,uuid,integer) to anon,authenticated;
grant execute on function zayeat_price_history.admin_history(integer) to authenticated;
create function public.waste_price_history_catalog() returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_price_history.catalog()$$;
create function public.waste_price_history(p_source text,p_source_id uuid,p_limit integer default 100) returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_price_history.history(p_source,p_source_id,p_limit)$$;
create function public.admin_waste_price_history(p_limit integer default 100) returns jsonb language sql stable security invoker set search_path='' as $$select zayeat_price_history.admin_history(p_limit)$$;
revoke all on function public.waste_price_history_catalog(),public.waste_price_history(text,uuid,integer),public.admin_waste_price_history(integer) from public,anon,authenticated;
grant execute on function public.waste_price_history_catalog(),public.waste_price_history(text,uuid,integer) to anon,authenticated;
grant execute on function public.admin_waste_price_history(integer) to authenticated;
