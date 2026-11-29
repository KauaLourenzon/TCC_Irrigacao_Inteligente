# Irrigação Inteligente

Aplicativo Flutter do TCC para monitoramento e controle de uma planta por meio de um ESP32. O projeto está em fase de protótipo integrado: o app usa autenticação e persistência no Supabase, enquanto o ESP32 oferece a API local para telemetria e comandos.

## Estado atual

- A branch de trabalho atual é `master`.
- O Supabase é obrigatório para entrar no aplicativo e salvar plantas, configurações, histórico e preferências.
- O usuário de teste atual é `teste@irrigacao.local`; as plantas anteriores foram removidas para reiniciar os testes.
- A Válvula 1 é apresentada como **Nebulização** e a Válvula 2 é fixa como **Inundação**. Não existe mais editor do nome/modo da Válvula 2.
- O firmware atual está com `SIMULAR_SENSORES = false` e lê os sensores físicos.
- Durante os testes de bancada, o potenciômetro ligado à entrada do solo representa temporariamente o sensor de umidade do solo.

## Contexto do aplicativo

O aplicativo permite cadastrar e acompanhar plantas, configurar cuidados e controlar a irrigação. O fluxo principal é:

1. Cadastrar a planta por foto ou por nome popular/científico.
2. Escolher configurações sugeridas pela IA ou personalizar os cuidados.
3. Configurar o modo de irrigação: **Manual**, **Programado** ou **Inteligente**.
4. Configurar a conexão Wi-Fi do ESP32 pelo fluxo de Access Point.

Áreas principais:

- **Início:** dashboard com umidade do solo, temperatura, umidade do ar, luminosidade, próxima rega e modo atual.
- **Controle:** alteração do modo e dos parâmetros da planta selecionada.
- **Planta:** edição da identificação, configuração do ESP32, notificações e exclusão.
- **Histórico:** leituras de sensores, eventos de irrigação e gráficos por período.

O sistema prevê notificações configuráveis de irrigação realizada, luminosidade excedente, estresse térmico, solo seco, clima seco, fim da rega manual e trava de segurança. Alertas críticos — reservatório vazio, corte de emergência, perda de conexão e anomalias dos sensores — serão automáticos e não poderão ser desativados.

## Requisitos para desenvolvimento

Para executar no Android, instale Flutter **3.47.9 ou superior** no canal stable, Android Studio, Android SDK Platform **37**, Build-Tools, Command-line Tools, Platform-Tools, Android Emulator (se necessário), Java/JDK **17** e Git.

O Visual Studio não é necessário para executar no Android. Ele só é necessário para executar como desktop Windows.

```powershell
flutter doctor
flutter doctor -v
```

Se o Flutter não localizar o Android SDK:

```powershell
flutter config --android-sdk "$env:LOCALAPPDATA\Android\Sdk"
flutter doctor --android-licenses
```

## Instalação

```powershell
git clone <URL_DO_REPOSITORIO>
cd TCC_App
flutter pub get
```

O comando `flutter pub get` instala todas as dependências declaradas no `pubspec.yaml`, incluindo gerenciamento de estado, rotas, Supabase, HTTP, câmera, permissões, notificações, gráficos, persistência local e conectividade.

## Executando no Android

```powershell
flutter emulators
flutter emulators --launch <ID_DO_EMULADOR>
flutter devices
flutter run -d <ID_DO_DISPOSITIVO>
```

Exemplo:

```powershell
flutter run -d emulator-5554
```

Para executar no navegador:

```powershell
flutter run -d chrome
```

### Executar conectado ao Supabase

O aplicativo exige o Supabase. Use apenas a chave publicável no aplicativo; nunca use uma chave `secret` ou `service_role` no Flutter.

No PowerShell:

```powershell
flutter run -d emulator-5554 `
  --dart-define=SUPABASE_URL=https://tozjqzhuwluzzpnwwhys.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=SUA_CHAVE_PUBLICAVEL
```

No PowerShell, a chave pode ser lida de um arquivo `.env` apenas se ela for repassada ao Flutter como `--dart-define`; o Flutter não carrega `.env` automaticamente.

Para trabalhar com migrations pela CLI, o projeto já possui a pasta
`supabase/` inicializada. A CLI pode ser executada sem instalação global:

```powershell
npx supabase --version
npx supabase init
```

O comando `supabase link` só deve ser executado depois de autenticar a CLI e
informar o project ref do painel Supabase. Não coloque tokens de acesso no
repositório.

## Primeiro acesso e dados de teste

No primeiro acesso, o aplicativo abre o processo de cadastro da planta. Com o Supabase configurado, a planta e suas configurações são salvas remotamente para o usuário autenticado. Preferências de interface e alguns estados locais continuam usando `SharedPreferences`.

Para limpar as plantas e reiniciar o teste no emulador Android:

```powershell
adb shell pm clear com.tcc.irrigacao_inteligente
```

Se `adb` não estiver no PATH do Windows:

```powershell
& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" shell pm clear com.tcc.irrigacao_inteligente
```

## Comandos úteis

```powershell
flutter analyze
flutter test
flutter clean
flutter pub get
.\android\gradlew.bat --stop
```

## Estrutura do projeto

```text
lib/app/                 # Tema e inicialização
lib/core/                # Configurações e erros compartilhados
lib/data/                # Repositórios e serviços
lib/domain/              # Modelos e contratos de negócio
lib/features/mock_ui/    # Fluxos e telas simuladas atuais
android/                 # Configuração Android e Gradle
ios/                     # Configuração iOS
test/                    # Testes automatizados
pubspec.yaml             # Dependências Flutter
```

## Observações

- A leitura atual do firmware é física: BME280, VEML7700, boia e entrada analógica do solo. O potenciômetro continua sendo usado no lugar do sensor de umidade do solo durante os testes de bancada.
- A telemetria atual do firmware é feita em intervalos definidos pelas constantes do arquivo `.ino`; confira o valor antes de validar o comportamento temporal.
- O app reconhece o ESP32 pela API local e bloqueia comandos quando o dispositivo está offline ou o reservatório está sem água.
- A identificação por IA ainda é representada por opções simuladas, mas o cadastro já permite tirar uma foto ou escolher uma imagem da galeria; a exclusão é feita pelo ícone de lixeira.
- O app exibe `--` e um aviso amarelo quando o BME280 ou o VEML7700 não estão disponíveis.
- O gráfico do histórico usa somente leituras reais; sem dados, ele informa que ainda não há leituras.
- Após o app ficar sem solicitar telemetria, o ESP32 grava telemetria em fila persistente no LittleFS a cada 5 minutos e registra eventos imediatamente. Ao reconectar, o app processa e confirma os itens enviados.
- No modo manual, o bloco de edição de válvulas foi removido; permanecem somente os comandos de Nebulização e Inundação.
- No modo programado, cada horário pode terminar por duração ou umidade do solo, e essa escolha deve ser preservada ao salvar e reabrir a tela.
- Não inclua chaves, senhas ou credenciais no código versionado. Para integrações reais, utilize variáveis de ambiente ou `--dart-define`.
