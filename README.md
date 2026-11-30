# Ecoflow — Irrigação Inteligente

Projeto de Trabalho de Conclusão de Curso para monitoramento e controle da irrigação de plantas usando um aplicativo Flutter, Supabase e ESP32.

## Visão geral

O Ecoflow permite cadastrar plantas, receber recomendações da IA, configurar diferentes modos de irrigação, acompanhar sensores, consultar o histórico e operar o ESP32 pela rede local.

Principais recursos:

- Cadastro e edição por foto, nome popular ou nome científico.
- Escolha do tamanho do vaso — pequeno, médio ou grande — usada somente pela IA durante a análise.
- Identificação com OpenAI e evidências opcionais da Pl@ntNet.
- Modos Manual, Programado e Inteligente.
- Persistência de plantas, configurações, histórico e preferências no Supabase.
- Dashboard, histórico de leituras e eventos.
- Configuração do Wi-Fi do ESP32 pelo Access Point do dispositivo.
- Bloqueio de comandos quando o ESP32 está offline, instável ou sem água.
- Fila offline persistente no ESP32 usando LittleFS.
- Notificações locais para eventos e alertas.

## Arquitetura

~~~text
Aplicativo Flutter
   ├── Supabase Auth, Database e Storage
   ├── Edge Function identify-plant
   │      ├── OpenAI
   │      └── Pl@ntNet (quando configurada)
   └── API HTTP local do ESP32
          ├── Sensores físicos
          ├── Atuadores de irrigação
          └── Fila offline no LittleFS
~~~

O ESP32 não acessa o Supabase diretamente no fluxo principal. O aplicativo lê e grava os dados persistidos no Supabase e conversa com o ESP32 pela API local. O firmware possui suporte a um endpoint de nuvem opcional, desativado por padrão.

## Estrutura

~~~text
TCC_App/
  lib/                         Aplicativo Flutter
  android/                     Configuração Android e ícones
  test/                        Testes automatizados
  supabase/migrations/         Migrations do banco
  supabase/functions/          Edge Functions
  icons/                       Ícones do Ecoflow

TCC_Firmware_ESP32/
  Irrigacao_inteligente.ino    Firmware do ESP32

TODO.txt                      Checklist de testes
CONTEXTO_PROJETO_CODEX.txt    Contexto técnico
~~~

## Requisitos

- Flutter 3.47.9 ou superior, canal stable.
- Android Studio, Android SDK Platform 37 e Build-Tools.
- Java/JDK 17.
- Git.
- Arduino IDE com suporte à placa ESP32.
- Biblioteca ArduinoJson versão 7.

Verifique o ambiente com:

~~~powershell
flutter doctor -v
~~~

## Executar o aplicativo

~~~powershell
cd TCC_App
flutter pub get
flutter run -d <ID_DO_DISPOSITIVO> `
  --dart-define=SUPABASE_URL=https://<PROJECT_REF>.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<CHAVE_PUBLICAVEL>
~~~

O Flutter não carrega arquivos .env automaticamente. Nunca use uma chave secret ou service_role no aplicativo. Não versione chaves reais no repositório; o arquivo .env.example contém apenas valores de exemplo.

Para limpar os dados locais durante os testes:

~~~powershell
adb shell pm clear com.tcc.irrigacao_inteligente
~~~

## Supabase e IA

As migrations ficam em TCC_App/supabase/migrations/. A Edge Function fica em:

~~~text
TCC_App/supabase/functions/identify-plant/index.ts
~~~

A função recebe a foto e/ou os nomes da planta, além do tamanho do vaso, e chama a OpenAI. Quando configurada, a Pl@ntNet fornece candidatos adicionais para melhorar a identificação.

Configure os segredos apenas no Supabase:

~~~powershell
npx supabase secrets set OPENAI_API_KEY=<CHAVE_OPENAI>
npx supabase secrets set PLANTNET_API_KEY=<CHAVE_PLANTNET>
~~~

Publique a função usando o project ref do projeto:

~~~powershell
npx supabase functions deploy identify-plant --project-ref <PROJECT_REF>
~~~

O tamanho do vaso aparece somente no cadastro ou edição da planta. Ele é enviado ao prompt, não é salvo como configuração de irrigação e não aparece no fluxo normal do aplicativo.

## Gerar o APK

~~~powershell
cd TCC_App
flutter build apk --release `
  --build-name=1.0.0 `
  --build-number=1 `
  --dart-define=SUPABASE_URL=https://<PROJECT_REF>.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<CHAVE_PUBLICAVEL>
~~~

O APK será gerado em:

~~~text
build/app/outputs/flutter-apk/app-release.apk
~~~

O nome exibido no Android é Ecoflow. Os ícones ficam em TCC_App/icons/ e os recursos Android em android/app/src/main/res/. O ícone de notificação é um drawable monocromático transparente separado do ícone principal.

## Firmware e hardware

O firmware está em TCC_Firmware_ESP32/Irrigacao_inteligente.ino.

| Componente | GPIO |
|---|---:|
| Bomba | 5 |
| Válvula 1 — Nebulização | 18 |
| Válvula 2 — Inundação | 19 |
| Sensor de umidade do solo | 34 |
| Boia do reservatório | 27 |
| I2C SDA | 21 |
| I2C SCL | 22 |

Sensores:

- BME280 para temperatura, pressão e umidade do ar.
- VEML7700 para luminosidade.
- Sensor analógico de umidade do solo no GPIO34.
- Boia do reservatório no GPIO27.

### Calibração do solo

A conversão atual usa ADC de 12 bits com atenuação ADC_11db:

- ADC seco: 3200 → 0%.
- ADC molhado: 1400 → 100%.

Esses valores são uma calibração inicial e devem ser validados com o sensor real em condição seca e molhada. Durante a calibração, o firmware imprime temporariamente no Monitor Serial:

~~~text
Solo ADC: XXXX | umidade: XX.X%
~~~

Após confirmar os valores reais, essa mensagem de depuração pode ser removida.

### Boia

A boia usa INPUT_PULLUP:

- Contato fechado com GND (LOW) → reservatório vazio.
- Sem contato (HIGH) → reservatório com água.

O firmware aguarda a estabilização da leitura antes de publicar o estado e corta a irrigação imediatamente quando detecta falta de água.

## Verificação

~~~powershell
cd TCC_App
flutter analyze
flutter test
~~~

O firmware deve ser compilado e carregado pela Arduino IDE, com a placa ESP32 e a porta serial corretas selecionadas.

## Limitações conhecidas

- A calibração do sensor de umidade depende do modelo do sensor, do substrato e da instalação física.
- Notificações em segundo plano e telemetria em nuvem contínua não fazem parte do escopo principal desta entrega.
- O APK release local é destinado a instalação direta para testes e apresentação. Publicação na Play Store exige uma chave de assinatura própria.
