-- مسار — قفل كود التسليم بعد 5 محاولات + تأكيد التسليم يدويًا من الإدارة
-- شغّل الملف ده مرة واحدة في Supabase SQL Editor.
-- آمن للتشغيل أكتر من مرة (if not exists / create or replace).

-- 1) أعمدة جديدة: عدّاد المحاولات وحالة القفل على الطلب نفسه، وتسجيل التأكيد اليدوي
alter table public.order_secrets add column if not exists locked_at timestamptz;
alter table public.orders add column if not exists delivery_attempts integer not null default 0;
alter table public.orders add column if not exists delivery_locked_at timestamptz;
alter table public.orders add column if not exists manual_delivery_at timestamptz;
alter table public.orders add column if not exists manual_delivery_by uuid;

-- 2) التسليم بالكود: يعدّ المحاولات الغلط، وبعد 5 محاولات يقفل الطلب نهائيًا
create or replace function public.verify_delivery(p_order_id uuid, p_otp text) returns boolean
language plpgsql security definer set search_path to 'public' as $function$
declare
  o orders;
  s order_secrets;
  v_comm numeric;
  v_attempts integer;
begin
  select * into o from orders where id = p_order_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if o.driver_id is distinct from auth.uid() then raise exception 'غير مصرح لك بتسليم هذا الطلب'; end if;
  if o.status is distinct from 'picked_up' then raise exception 'الطلب ليس في حالة النقل'; end if;
  if o.delivery_locked_at is not null then
    raise exception 'كود التسليم مقفول لهذا الطلب بعد 5 محاولات غلط، تواصل مع الإدارة';
  end if;
  select * into s from order_secrets where order_id = p_order_id for update;
  if not found then raise exception 'لا يوجد كود لهذا الطلب'; end if;
  if coalesce(s.attempts, 0) >= 5 then
    update order_secrets set locked_at = coalesce(locked_at, now()) where order_id = p_order_id;
    update orders set delivery_locked_at = coalesce(delivery_locked_at, now()), delivery_attempts = coalesce(s.attempts, 0) where id = p_order_id;
    raise exception 'كود التسليم مقفول لهذا الطلب بعد 5 محاولات غلط، تواصل مع الإدارة';
  end if;
  if s.otp_code is distinct from trim(p_otp) then
    v_attempts := coalesce(s.attempts, 0) + 1;
    update order_secrets
       set attempts = v_attempts,
           locked_at = case when v_attempts >= 5 then now() else locked_at end
     where order_id = p_order_id;
    update orders
       set delivery_attempts = v_attempts,
           delivery_locked_at = case when v_attempts >= 5 then now() else delivery_locked_at end
     where id = p_order_id;
    return false;
  end if;
  v_comm := round(o.price * 0.05, 2);
  update orders set status = 'delivered', commission = v_comm where id = p_order_id;
  update profiles set wallet_balance = wallet_balance - v_comm where id = o.driver_id;
  return true;
end $function$;

-- 3) تأكيد التسليم يدويًا من الإدارة (للطلبات اللي في الطريق أو المقفولة)
create or replace function public.admin_manual_confirm_delivery(p_order_id uuid) returns void
language plpgsql security definer set search_path to 'public' as $function$
declare
  o orders;
  v_comm numeric;
begin
  if not is_admin() then raise exception 'غير مسموح'; end if;
  select * into o from orders where id = p_order_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if o.status = 'delivered' then raise exception 'الطلب متسجل كمُسلَّم بالفعل'; end if;
  if o.status is distinct from 'picked_up' and o.delivery_locked_at is null then
    raise exception 'التأكيد اليدوي متاح للطلبات اللي في الطريق أو المقفولة فقط';
  end if;
  v_comm := round(o.price * 0.05, 2);
  update orders
     set status = 'delivered',
         commission = v_comm,
         manual_delivery_at = now(),
         manual_delivery_by = auth.uid()
   where id = p_order_id;
  if o.driver_id is not null then
    update profiles set wallet_balance = wallet_balance - v_comm where id = o.driver_id;
  end if;
end $function$;

-- 4) توليد كود تسليم جديد للعميل (ويفتح القفل ويرجّع العدّاد صفر)
create or replace function public.admin_regenerate_otp(p_order_id uuid) returns text
language plpgsql security definer set search_path to 'public' as $function$
declare
  o orders;
  v_code text;
begin
  if not is_admin() then raise exception 'غير مسموح'; end if;
  select * into o from orders where id = p_order_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;
  if o.status = 'delivered' then raise exception 'الطلب مُسلَّم بالفعل'; end if;
  v_code := lpad((floor(random() * 9000) + 1000)::text, 4, '0');
  update order_secrets set otp_code = v_code, attempts = 0, locked_at = null where order_id = p_order_id;
  if not found then
    insert into order_secrets (order_id, otp_code, attempts) values (p_order_id, v_code, 0);
  end if;
  update orders set delivery_attempts = 0, delivery_locked_at = null where id = p_order_id;
  return v_code;
end $function$;
