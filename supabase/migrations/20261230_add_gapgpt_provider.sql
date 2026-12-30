-- GapGPT provider support for Varnix AI.
alter table public.ai_models drop constraint if exists ai_models_provider_check;
alter table public.ai_models add constraint ai_models_provider_check
check (provider = any (array['openrouter','groq','gemini','mistral','deepseek','together','fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai','qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax','gapgpt']));

alter table public.provider_api_keys drop constraint if exists provider_api_keys_provider_check;
alter table public.provider_api_keys add constraint provider_api_keys_provider_check
check (provider = any (array['openrouter','groq','gemini','mistral','deepseek','together','fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai','qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax','gapgpt']));

create or replace function public.admin_store_provider_key(p_provider text, p_label text, p_api_key text)
returns table(id uuid, provider text, label text, key_hint text, is_active boolean, created_at timestamptz)
language plpgsql security definer set search_path to 'public', 'vault'
as $function$
declare
  v_secret_id uuid;
  v_key text := trim(coalesce(p_api_key, ''));
begin
  if not public.is_admin() then raise exception 'admin_required' using errcode = '42501'; end if;
  if p_provider not in ('openrouter','kilo','groq','gemini','mistral','deepseek','together','fireworks','cerebras','deepinfra','cohere','novita','nvidia','xai','openai','qwen','zai','moonshot','huggingface','sambanova','siliconflow','minimax','gapgpt') then raise exception 'unsupported_provider'; end if;
  if length(v_key) < 12 or length(v_key) > 512 then raise exception 'invalid_api_key'; end if;
  if length(trim(coalesce(p_label,''))) < 1 or length(trim(p_label)) > 80 then raise exception 'invalid_label'; end if;
  select vault.create_secret(v_key, 'varnix:' || p_provider || ':' || gen_random_uuid()::text, 'Varnix AI provider API key') into v_secret_id;
  return query insert into public.provider_api_keys(provider,label,key_hint,vault_secret_id)
    values (p_provider,trim(p_label),right(v_key,4),v_secret_id)
    returning provider_api_keys.id,provider_api_keys.provider,provider_api_keys.label,provider_api_keys.key_hint,provider_api_keys.is_active,provider_api_keys.created_at;
end;
$function$;
