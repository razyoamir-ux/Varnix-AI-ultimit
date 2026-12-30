-- GapGPT provider controls, key lifecycle, and provider selection support.
alter table public.ai_models drop constraint if exists ai_models_provider_check;
alter table public.ai_models add constraint ai_models_provider_check
check (provider = any (array[
  'gapgpt','openrouter','kilo','groq','gemini','mistral','deepseek','together',
  'fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai',
  'qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax'
]));

alter table public.provider_api_keys drop constraint if exists provider_api_keys_provider_check;
alter table public.provider_api_keys add constraint provider_api_keys_provider_check
check (provider = any (array[
  'gapgpt','openrouter','kilo','groq','gemini','mistral','deepseek','together',
  'fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai',
  'qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax'
]));

create or replace function public.admin_set_primary_provider(p_provider text)
returns text language plpgsql security definer set search_path to 'public'
as $function$
begin
  if not public.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_provider is not null and p_provider not in (
    'gapgpt','openrouter','kilo','groq','gemini','mistral','deepseek','together',
    'fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai',
    'qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax'
  ) then raise exception 'unsupported_provider'; end if;
  if p_provider is not null and not exists (
    select 1 from public.provider_api_keys where provider=p_provider and is_active=true
  ) then raise exception 'no_active_provider_key'; end if;
  update public.app_config set primary_provider=p_provider, updated_at=now() where id=true;
  return coalesce(p_provider,'model_default');
end;
$function$;

create or replace function public.admin_delete_provider_key(p_id uuid)
returns boolean language plpgsql security definer set search_path to 'public','vault'
as $function$
declare
  v_secret_id uuid;
  v_provider text;
begin
  if not public.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  select vault_secret_id, provider into v_secret_id, v_provider
    from public.provider_api_keys where id=p_id for update;
  if not found then raise exception 'key_not_found'; end if;
  delete from public.provider_api_keys where id=p_id;
  if v_secret_id is not null and not exists (
    select 1 from public.provider_api_keys where vault_secret_id=v_secret_id
  ) then
    delete from vault.secrets where id=v_secret_id;
  end if;
  if not exists (
    select 1 from public.provider_api_keys where provider=v_provider and is_active=true
  ) then
    update public.app_config set primary_provider=null, updated_at=now()
    where id=true and primary_provider=v_provider;
  end if;
  return true;
end;
$function$;

revoke all on function public.admin_delete_provider_key(uuid) from public, anon;
grant execute on function public.admin_delete_provider_key(uuid) to authenticated, service_role;
revoke all on function public.admin_set_primary_provider(text) from public, anon;
grant execute on function public.admin_set_primary_provider(text) to authenticated, service_role;
