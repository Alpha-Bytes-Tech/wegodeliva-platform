-- Live order updates over Supabase Realtime (ADR 0004). Not yet applied: apply to the staging
-- project, then rename this file to the version Supabase records.
--
-- Laravel broadcasts on private channels with the service-role key. Apps connect with the anon
-- key plus a short-lived token Laravel signs with the project's JWT secret. The token carries
-- `channels`, the list of topics that user may read (for example "order:<uuid>").
--
-- Apps may only listen: there is no insert policy, so no app can send on any channel, and a
-- token can read only the channels it lists.

drop policy if exists "Apps read the channels their token lists" on realtime.messages;

create policy "Apps read the channels their token lists"
on realtime.messages
for select
to authenticated
using (
  realtime.messages.extension = 'broadcast'
  and coalesce(auth.jwt() -> 'channels', '[]'::jsonb) ? (select realtime.topic())
);
