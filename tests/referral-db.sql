begin;
-- Fixtures are isolated inside a transaction; no customer/test data is retained.
insert into auth.users(id,email,email_confirmed_at,aud,role) values
 ('8c3f6b11-628a-413b-8adc-0a7000000001','referral-test-a@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000002','referral-test-b@example.invalid',now(),'authenticated','authenticated'),
 ('8c3f6b11-628a-413b-8adc-0a7000000003','referral-test-c@example.invalid',now(),'authenticated','authenticated');
insert into public.customers(id,file_no,first_name,last_name,phone,address,account_user_id,email) values
 ('8c3f6b11-628a-413b-8adc-0a7100000001',900004991,'Test','A','test-900004991','TEST','8c3f6b11-628a-413b-8adc-0a7000000001','referral-test-a@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000002',900004992,'Test','B','test-900004992','TEST','8c3f6b11-628a-413b-8adc-0a7000000002','referral-test-b@example.invalid'),
 ('8c3f6b11-628a-413b-8adc-0a7100000003',900004993,'Test','C','test-900004993','TEST','8c3f6b11-628a-413b-8adc-0a7000000003','referral-test-c@example.invalid');
do $$ begin
 if has_function_privilege('anon','public.customer_referral(uuid)','EXECUTE') then raise exception 'anonymous RPC exposed';end if;
 if has_table_privilege('authenticated','zayeat_referral.invites','SELECT') or has_table_privilege('authenticated','zayeat_referral.codes','INSERT') then raise exception 'direct table access exposed';end if;
end $$;
set local role authenticated;
do $$
declare a jsonb;b jsonb;code uuid;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.customer_referral();code:=(a->>'code')::uuid;
 if code is null or (public.customer_referral()->>'code')::uuid<>code then raise exception 'unstable referral code';end if;
 begin perform public.customer_referral(code);raise exception 'self-referral accepted';exception when others then if sqlerrm<>'Invalid referral code' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000002',true);
 begin perform public.customer_referral('00000000-0000-0000-0000-000000000000');raise exception 'invalid referral accepted';exception when others then if sqlerrm<>'Invalid referral code' then raise;end if;end;
 b:=public.customer_referral(code);
 if not (b->>'claimed')::boolean or (b->>'eligible')::boolean then raise exception 'claim state incorrect';end if;
 begin perform public.customer_referral(code);raise exception 'duplicate accepted';exception when others then if sqlerrm<>'Referral already registered' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.customer_referral();
 if (a->>'invited')::int<>1 or (a->>'completed')::int<>0 then raise exception 'incorrect initial counts';end if;
end $$;
reset role;
insert into public.customer_requests(customer_id,items,status,actual_weight_kg) values
 ('8c3f6b11-628a-413b-8adc-0a7100000002','[{"name":"test","count":1}]','completed',1),
 ('8c3f6b11-628a-413b-8adc-0a7100000003','[{"name":"test","count":1}]','new',null);
set local role authenticated;
do $$
declare a jsonb;code uuid;
begin
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000001',true);
 a:=public.customer_referral();code:=(a->>'code')::uuid;
 if (a->>'completed')::int<>1 then raise exception 'completed count incorrect';end if;
 perform set_config('request.jwt.claim.sub','8c3f6b11-628a-413b-8adc-0a7000000003',true);
 begin perform public.customer_referral(code);raise exception 'late claim accepted';exception when others then if sqlerrm<>'Referral must precede first collection request' then raise;end if;end;
end $$;
reset role;
rollback;
select 'PASS: referral authorization, stable code, self/invalid/duplicate/late rejection, successful claim and completed count; rolled back' as result;