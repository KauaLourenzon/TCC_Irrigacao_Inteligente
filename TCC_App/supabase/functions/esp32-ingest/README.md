# Ingestao do ESP32

A funcao recebe os POSTs enviados pelo firmware em:

```text
https://tozjqzhuwluzzpnwwhys.supabase.co/functions/v1/esp32-ingest/telemetry
https://tozjqzhuwluzzpnwwhys.supabase.co/functions/v1/esp32-ingest/events
```

O firmware deve usar um token exclusivo por dispositivo. Apenas o hash do
token fica em `public.esp32_devices`; o token nunca deve ser substituido pela
publishable key ou pela `service_role` key.

## Deploy

Depois de aplicar a migration `20261123120000_esp32_cloud_ingest.sql`:

```powershell
npm.cmd exec --yes supabase -- functions deploy esp32-ingest --project-ref tozjqzhuwluzzpnwwhys
```

As variaveis `SUPABASE_URL` e `SUPABASE_SERVICE_ROLE_KEY` sao fornecidas pelo
ambiente da Edge Function. A `service_role` nao deve ser colocada no firmware.

## Provisionamento e notificacoes

O app chama a funcao autenticada `esp32-provision` depois de receber a
primeira telemetria do ESP32. Ela cria/atualiza `esp32_devices`, devolve um
token temporario em texto apenas para o app e o app grava esse token no ESP32
pela rede local. O token nao deve ser colocado no codigo-fonte.

O ESP32 envia somente eventos para esta funcao. Leituras periodicas continuam
locais; eventos sao enviados na hora e ficam no LittleFS se a Internet estiver
indisponivel. A funcao grava o evento, consulta as preferencias da planta e
envia FCM para os celulares ativos do usuario.

Eventos criticos sem opcao de desligamento: reservatorio, parada de emergencia
e anomalias dos sensores. Eventos configuraveis: conclusao de irrigacao,
conclusao manual, trava de seguranca, estresse termico, luminosidade e umidade.
Alertas de luminosidade sao bloqueados das 17:00 as 05:00 tanto no firmware
quanto no backend.

## Cadastro manual de um dispositivo de teste

Substitua os UUIDs e o MAC pelos valores reais:

```sql
insert into public.esp32_devices
  (user_id, plant_id, device_id, token_hash, name)
values
  (
    'USER_UUID',
    'PLANT_UUID',
    'AA:BB:CC:DD:EE:FF',
    encode(digest('esp32-token-de-teste-2026', 'sha256'), 'hex'),
    'ESP32 de teste'
  );
```

No firmware, o token deve ser gravado pela rota local `/api/device-token`.
Para um teste manual, use o mesmo valor enviado no header `Authorization`.

Para testar sem o ESP32, o corpo de telemetria deve conter o mesmo `device_id`
e um `client_id` novo:

```powershell
curl.exe -X POST `
  "https://tozjqzhuwluzzpnwwhys.supabase.co/functions/v1/esp32-ingest/telemetry" `
  -H "Authorization: Bearer esp32-token-de-teste-2026" `
  -H "Content-Type: application/json" `
  -d '{"client_id":"teste-telemetria-001","device_id":"AA:BB:CC:DD:EE:FF","timestamp":1763900000,"sensores":{"umidade_solo":45,"temperatura":25,"umidade_ar":60,"luminosidade":300,"bme280_ok":true,"veml7700_ok":true}}'
```

Uma resposta `200` confirma a entrada. Repetir o mesmo `client_id` deve ser
idempotente e nao criar outra leitura.
