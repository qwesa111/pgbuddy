begin;

create or replace function public._notification_campaign_push_queue_tracking_v1()
returns trigger
language plpgsql
security definer
set search_path=pg_catalog,public
as $$
begin
  if new.campaign_id is not null then
    update public.admin_notifications
    set devices_expanded=devices_expanded+1
    where id=new.campaign_id;

    update public.admin_notification_recipients
    set push_enqueued=true
    where campaign_id=new.campaign_id
      and user_id=new.user_id
      and not push_enqueued;
  end if;
  return new;
end
$$;

revoke all on function public._notification_campaign_push_queue_tracking_v1()
  from public,anon,authenticated;

drop trigger if exists notification_campaign_push_queue_tracking
  on public.notification_push_queue;
create trigger notification_campaign_push_queue_tracking
after insert on public.notification_push_queue
for each row execute function public._notification_campaign_push_queue_tracking_v1();

update public.admin_notifications c
set devices_expanded=(
  select count(*)::integer
  from public.notification_push_queue q
  where q.campaign_id=c.id
)
where c.devices_expanded is distinct from (
  select count(*)::integer
  from public.notification_push_queue q
  where q.campaign_id=c.id
);

update public.admin_notification_recipients r
set push_enqueued=true
where not r.push_enqueued
  and exists (
    select 1
    from public.notification_push_queue q
    where q.campaign_id=r.campaign_id
      and q.user_id=r.user_id
  );

comment on column public.admin_notification_recipients.push_enqueued is
  'True when at least one device-specific push queue row exists; this does not confirm FCM acceptance or device receipt.';

comment on column public.admin_notifications.devices_expanded is
  'Count of device-specific push queue rows created for this campaign, including multiple devices per recipient.';

notify pgrst,'reload schema';
commit;
