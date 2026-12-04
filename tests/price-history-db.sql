begin;
insert into public.waste_prices(id,name,price_per_kg) values('8c3f6b11-628a-413b-8adc-0a7400000001','TEST price history',100);
update public.waste_prices set price_per_kg=120 where id='8c3f6b11-628a-413b-8adc-0a7400000001';
update public.waste_prices set price_per_kg=120 where id='8c3f6b11-628a-413b-8adc-0a7400000001';
insert into public.site_files(id,placement,original_name,storage_path,mime_type,size_bytes,caption,price,is_published) values
 ('8c3f6b11-628a-413b-8adc-0a7400000002','products','test.jpg','test-only/price-history.jpg','image/jpeg',1,'TEST public product','۳۵/۰۰۰',true),
 ('8c3f6b11-628a-413b-8adc-0a7400000003','products','test2.jpg','test-only/price-history-hidden.jpg','image/jpeg',1,'TEST unpublished product','98765',false);
update public.site_files set price='۴۰/۰۰۰' where id='8c3f6b11-628a-413b-8adc-0a7400000002';
update public.site_files set price='تماس بگیرید' where id='8c3f6b11-628a-413b-8adc-0a7400000002';
do $$begin if has_table_privilege('anon','zayeat_price_history.entries','SELECT') or has_function_privilege('anon','public.admin_waste_price_history(integer)','EXECUTE') then raise exception 'private archive exposed';end if;end$$;
set local role anon;
do $$declare a jsonb;b jsonb;
begin
 a:=public.waste_price_history('daily','8c3f6b11-628a-413b-8adc-0a7400000001');
 if jsonb_array_length(a)<>2 or (a->0->>'numeric_price')::numeric<>120 or (a->1->>'numeric_price')::numeric<>100 then raise exception 'daily history incorrect or duplicate';end if;
 a:=public.waste_price_history('product','8c3f6b11-628a-413b-8adc-0a7400000002');
 if jsonb_array_length(a)<>3 or a->0->>'numeric_price' is not null or (a->1->>'numeric_price')::numeric<>40000 or (a->2->>'numeric_price')::numeric<>35000 then raise exception 'product text parsing/history incorrect';end if;
 b:=public.waste_price_history_catalog();
 if exists(select 1 from jsonb_array_elements(b) r where r->>'source_id'='8c3f6b11-628a-413b-8adc-0a7400000003') then raise exception 'unpublished catalog leak';end if;
 if jsonb_array_length(public.waste_price_history('product','8c3f6b11-628a-413b-8adc-0a7400000003'))<>0 then raise exception 'unpublished history leak';end if;
end $$;
reset role;
update public.site_files set is_published=false where id='8c3f6b11-628a-413b-8adc-0a7400000002';
delete from public.waste_prices where id='8c3f6b11-628a-413b-8adc-0a7400000001';
set local role anon;
do $$begin
 if jsonb_array_length(public.waste_price_history('product','8c3f6b11-628a-413b-8adc-0a7400000002'))<>0 or jsonb_array_length(public.waste_price_history('daily','8c3f6b11-628a-413b-8adc-0a7400000001'))<>0 then raise exception 'removed history still public';end if;
end$$;
reset role;
select set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users where role='owner' limit 1),true);
set local role authenticated;
do $$declare a jsonb;begin
 a:=public.admin_waste_price_history(200);
 if not exists(select 1 from jsonb_array_elements(a) r where r->>'source_id'='8c3f6b11-628a-413b-8adc-0a7400000001' and r->>'event'='removed') or not exists(select 1 from jsonb_array_elements(a) r where r->>'source_id'='8c3f6b11-628a-413b-8adc-0a7400000002' and r->>'event'='removed') then raise exception 'archive deletion event missing';end if;
end$$;
reset role;
rollback;
select 'PASS: daily/product price change capture, duplicate suppression, Persian grouping, text prices, publication privacy and admin removal archive; rolled back' as result;