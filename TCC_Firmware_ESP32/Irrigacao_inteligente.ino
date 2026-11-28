/*
 * TCC - Irrigacao Inteligente | Firmware inicial ESP32
 *
 * Nesta versao, solo, luminosidade e boia sao lidos pelos sensores fisicos.
 * Os sensores BME280, VEML7700, solo e boia sao lidos fisicamente.
 *
 * Dependencia: ArduinoJson (versao 7) instalada na Arduino IDE.
 */
#include <ArduinoJson.h>
#include <ESPmDNS.h>
#include <HTTPClient.h>
#include <LittleFS.h>
#include <Preferences.h>
#include <WiFiClientSecure.h>
#include <esp_system.h>
#include <WebServer.h>
#include <WiFi.h>
#include <Wire.h>
#include <math.h>
#include <time.h>

// ----------------------------- Pinagem -------------------------------------
constexpr uint8_t PIN_BOMBA = 5;             // D5 / GPIO5
constexpr uint8_t PIN_VALVULA_1 = 18;        // D18 / GPIO18 - nebulizacao
constexpr uint8_t PIN_VALVULA_2 = 19;        // D19 / GPIO19 - gotejamento
constexpr uint8_t PIN_SOLO = 34;              // D34 / GPIO34 - ADC
constexpr uint8_t PIN_BOIA = 27;              // D27 / GPIO27
constexpr uint8_t PIN_SDA = 21;               // D21 / GPIO21
constexpr uint8_t PIN_SCL = 22;               // D22 / GPIO22
constexpr uint8_t ENDERECO_VEML7700 = 0x10;
constexpr uint8_t REG_VEML7700_CONFIG = 0x00;
constexpr uint8_t REG_VEML7700_ALS = 0x04;
constexpr uint8_t REG_BME280_ID = 0xD0;
constexpr uint8_t REG_BME280_RESET = 0xE0;
constexpr uint8_t REG_BME280_CTRL_HUM = 0xF2;
constexpr uint8_t REG_BME280_STATUS = 0xF3;
constexpr uint8_t REG_BME280_CTRL_MEAS = 0xF4;
constexpr uint8_t REG_BME280_CONFIG = 0xF5;
constexpr uint8_t REG_BME280_DATA = 0xF7;

// Modulos de rele normalmente sao acionados em nivel LOW.
constexpr uint8_t RELE_LIGADO = LOW;
constexpr uint8_t RELE_DESLIGADO = HIGH;
constexpr uint8_t BOIA_SEM_AGUA = HIGH;

constexpr uint8_t MAX_HORARIOS = 8;
constexpr uint32_t INTERVALO_SENSORES_MS = 10000;
constexpr uint32_t INTERVALO_ESTABILIZACAO_BOIA_MS = 2000;
constexpr uint32_t INTERVALO_INATIVIDADE_APP_MS = 15000;
constexpr uint32_t INTERVALO_TELEMETRIA_FILA_MS = 5UL * 60UL * 1000UL;
constexpr uint32_t INTERVALO_TENTATIVA_WIFI_MS = 15000;
constexpr uint32_t INTERVALO_RESINCRONIZACAO_NTP_MS = 6UL * 60UL * 60UL * 1000UL;
constexpr uint16_t MAX_ITENS_FILA_OFFLINE = 288;
const char* CAMINHO_FILA_OFFLINE = "/offline_queue.jsonl";
const char* CAMINHO_FILA_TEMPORARIA = "/offline_queue.tmp";
const char* URL_BACKEND_EVENTOS =
    "https://tozjqzhuwluzzpnwwhys.supabase.co/functions/v1/esp32-ingest/events";

WebServer server(80);
Preferences preferences;

enum class Modo : uint8_t { Manual, Programado, Inteligente };

struct Horario {
  bool habilitado = false;
  uint8_t hora = 8;
  uint8_t minuto = 0;
  uint16_t duracao = 30;
  uint8_t valvula = 1;
  bool finalizarPorUmidade = false;
  float gatilhoUmidadeSolo = 35.0f;
  float alvoUmidadeSolo = 50.0f;
};

struct NotificacaoConfig {
  bool luminosidadeExcedente = false;
  float limiteLuminosidadeExcedente = 80.0f;
  bool luminosidadeInsuficiente = false;
  float limiteLuminosidadeInsuficiente = 100.0f;
  float luminosidadeIdeal = 60.0f;
  bool estresseTermico = false;
  float limiteTermico = 30.0f;
  bool soloSeco = false;
  float limiteSoloSeco = 35.0f;
  bool arSeco = false;
  float limiteArSeco = 35.0f;
};

struct Configuracao {
  Modo modo = Modo::Inteligente;
  uint16_t intervaloDias = 1;
  bool finalizarPorUmidade = false;
  float gatilhoUmidadeSolo = 35.0f;
  float alvoUmidadeSolo = 50.0f;
  bool manualDesativacaoAutomatica = true;
  uint16_t manualDuracaoSegundos = 30;
  uint16_t manualTempoSegurancaSegundos = 120;
  NotificacaoConfig notificacoes;
  Horario horarios[MAX_HORARIOS];
};

struct Leituras {
  float temperatura = 0.0f;
  float umidadeAr = 0.0f;
  float pressao = 0.0f;
  float luminosidade = 0.0f;
  float umidadeSolo = 0.0f;
  bool semAgua = false;
};

struct IrrigacaoAtiva {
  bool ativa = false;
  uint8_t valvula = 0;
  uint32_t inicio = 0;
  uint32_t duracao = 0;
  bool manual = false;
  bool desativacaoAutomatica = true;
  bool finalizarPorUmidade = false;
  float alvoUmidadeSolo = 50.0f;
};

Configuracao configuracao;
Leituras leituras;
IrrigacaoAtiva irrigacao;
String ultimoEvento = "boot";
uint32_t contadorEventos = 0;
time_t ultimoEventoInicio = 0;
uint32_t ultimoEventoDuracao = 0;
uint8_t ultimoEventoValvula = 0;
uint32_t ultimaLeitura = 0;
uint32_t ultimaRequisicaoTelemetriaApp = 0;
uint32_t ultimoRegistroTelemetriaFila = 0;
uint32_t ultimoHorarioExecutado = 0;
int32_t diaBaseProgramacao = -1;
bool relogioSincronizado = false;
bool wifiEstavaConectado = false;
bool veml7700Disponivel = false;
uint8_t enderecoBme280 = 0;
bool bme280Disponivel = false;
int32_t bme280TFine = 0;
uint16_t bme280T1 = 0;
int16_t bme280T2 = 0;
int16_t bme280T3 = 0;
uint16_t bme280P1 = 0;
int16_t bme280P2 = 0;
int16_t bme280P3 = 0;
int16_t bme280P4 = 0;
int16_t bme280P5 = 0;
int16_t bme280P6 = 0;
int16_t bme280P7 = 0;
int16_t bme280P8 = 0;
int16_t bme280P9 = 0;
uint8_t bme280H1 = 0;
int16_t bme280H2 = 0;
uint8_t bme280H3 = 0;
int16_t bme280H4 = 0;
int16_t bme280H5 = 0;
int8_t bme280H6 = 0;
uint32_t ultimaTentativaWiFi = 0;
uint32_t ultimaSincronizacaoNtp = 0;
bool littleFsDisponivel = false;
bool appJaSolicitouTelemetria = false;
bool alertaBme280Ativo = false;
bool alertaVeml7700Ativo = false;
bool alertaReservatorioAtivo = false;
bool boiaInicializada = false;
bool boiaLeituraAnterior = false;
bool boiaEstadoEstavel = false;
uint32_t inicioMudancaBoia = 0;
bool alertaLuminosidadeExcedenteAtivo = false;
bool alertaLuminosidadeInsuficienteAtivo = false;
bool alertaEstresseTermicoAtivo = false;
bool alertaSoloSecoAtivo = false;
bool alertaArSecoAtivo = false;
String linhasFilaOffline[MAX_ITENS_FILA_OFFLINE];

String modoTexto(Modo modo) {
  if (modo == Modo::Manual) return "manual";
  if (modo == Modo::Programado) return "programado";
  return "inteligente";
}

Modo textoModo(const String& texto) {
  if (texto == "manual") return Modo::Manual;
  if (texto == "programado") return Modo::Programado;
  return Modo::Inteligente;
}

void responderJson(int status, JsonDocument& documento) {
  String resposta;
  serializeJson(documento, resposta);
  server.send(status, "application/json; charset=utf-8", resposta);
}

void responderErro(int status, const String& mensagem) {
  JsonDocument documento;
  documento["ok"] = false;
  documento["erro"] = mensagem;
  responderJson(status, documento);
}

String gerarIdCliente(const char* tipo) {
  String dispositivo = WiFi.macAddress();
  dispositivo.replace(":", "");
  String id = String(tipo) + "_" + dispositivo + "_" +
              String(static_cast<uint32_t>(time(nullptr))) + "_" +
              String(millis()) + "_" + String(static_cast<uint32_t>(esp_random()), HEX);
  return id;
}

bool linhaDaFilaEhTipo(const String& linha, const char* tipo) {
  JsonDocument documento;
  if (deserializeJson(documento, linha)) return false;
  return String(documento["tipo"] | "") == tipo;
}

uint16_t carregarLinhasFilaOffline() {
  for (uint16_t i = 0; i < MAX_ITENS_FILA_OFFLINE; i++) {
    linhasFilaOffline[i] = "";
  }
  if (!littleFsDisponivel) return 0;
  File arquivo = LittleFS.open(CAMINHO_FILA_OFFLINE, FILE_READ);
  if (!arquivo) return 0;
  uint16_t total = 0;
  while (arquivo.available() && total < MAX_ITENS_FILA_OFFLINE) {
    String linha = arquivo.readStringUntil('\n');
    linha.trim();
    if (linha.isEmpty()) continue;
    linhasFilaOffline[total++] = linha;
  }
  arquivo.close();
  return total;
}

bool salvarLinhasFilaOffline(uint16_t total) {
  if (!littleFsDisponivel) return false;
  LittleFS.remove(CAMINHO_FILA_TEMPORARIA);
  File temporario = LittleFS.open(CAMINHO_FILA_TEMPORARIA, FILE_WRITE);
  if (!temporario) return false;
  for (uint16_t i = 0; i < total; i++) {
    temporario.println(linhasFilaOffline[i]);
  }
  temporario.close();
  LittleFS.remove(CAMINHO_FILA_OFFLINE);
  return LittleFS.rename(CAMINHO_FILA_TEMPORARIA, CAMINHO_FILA_OFFLINE);
}

uint16_t quantidadeFilaOffline() {
  return carregarLinhasFilaOffline();
}

bool adicionarItemFilaOffline(
  const char* tipo,
  const String& id,
  const String& corpo
) {
  if (!littleFsDisponivel) return false;

  JsonDocument item;
  item["tipo"] = tipo;
  item["id"] = id;
  item["corpo"] = corpo;
  String linha;
  serializeJson(item, linha);

  uint16_t total = carregarLinhasFilaOffline();
  if (total < MAX_ITENS_FILA_OFFLINE) {
    File arquivo = LittleFS.open(CAMINHO_FILA_OFFLINE, FILE_APPEND);
    if (!arquivo) return false;
    arquivo.println(linha);
    arquivo.close();
    return true;
  }

  // Ao atingir o limite, prioriza manter eventos e descarta a telemetria
  // mais antiga. Se a fila tiver somente eventos, descarta o mais antigo.
  int indiceDescarte = -1;
  for (uint16_t i = 0; i < total; i++) {
    if (linhaDaFilaEhTipo(linhasFilaOffline[i], "telemetria")) {
      indiceDescarte = i;
      break;
    }
  }
  if (indiceDescarte < 0) indiceDescarte = 0;
  Serial.println("Fila offline cheia; descartando o item mais antigo elegivel.");
  for (uint16_t i = indiceDescarte; i + 1 < total; i++) {
    linhasFilaOffline[i] = linhasFilaOffline[i + 1];
  }
  linhasFilaOffline[total - 1] = linha;
  return salvarLinhasFilaOffline(total);
}

bool enviarEventoParaNuvem(const String& corpo) {
  if (WiFi.status() != WL_CONNECTED) return false;
  const String token = preferences.getString("device_token", "");
  if (token.isEmpty()) return false;

  IPAddress enderecoBackend;
  const int dnsStatus = WiFi.hostByName(
      "tozjqzhuwluzzpnwwhys.supabase.co", enderecoBackend);
  if (dnsStatus != 1) {
    Serial.printf("[NUVEM] DNS falhou; heap=%u RSSI=%d\n",
                  ESP.getFreeHeap(), WiFi.RSSI());
    return false;
  }
  Serial.printf("[NUVEM] conectando %s heap=%u RSSI=%d\n",
                enderecoBackend.toString().c_str(),
                ESP.getFreeHeap(),
                WiFi.RSSI());

  WiFiClientSecure cliente;
  cliente.setInsecure();
  cliente.setTimeout(8000);
  HTTPClient http;
  if (!http.begin(cliente, URL_BACKEND_EVENTOS)) {
    Serial.println("[NUVEM] nao foi possivel iniciar HTTPS");
    return false;
  }
  http.setConnectTimeout(8000);
  http.setTimeout(8000);
  http.setReuse(false);
  http.useHTTP10(true);
  http.addHeader("Authorization", "Bearer " + token);
  http.addHeader("Content-Type", "application/json");
  const int status = http.POST(corpo);
  const bool sucesso = status >= 200 && status < 300;
  const String resposta = http.getString();
  if (sucesso) {
    Serial.printf("[NUVEM] evento enviado (HTTP %d): %s\n",
                  status, resposta.c_str());
  } else {
    const String erro = http.errorToString(status);
    Serial.printf("[NUVEM] evento nao enviado (HTTP %d, %s) IP=%s RSSI=%d\n",
                  status,
                  erro.c_str(),
                  WiFi.localIP().toString().c_str(),
                  WiFi.RSSI());
  }
  http.end();
  cliente.stop();
  return sucesso;
}

bool removerItemFilaOffline(const String& id) {
  const uint16_t total = quantidadeFilaOffline();
  uint16_t mantidos = 0;
  bool removido = false;
  for (uint16_t i = 0; i < total; i++) {
    JsonDocument item;
    if (deserializeJson(item, linhasFilaOffline[i])) continue;
    if (String(item["id"] | "") == id) {
      removido = true;
      continue;
    }
    linhasFilaOffline[mantidos++] = linhasFilaOffline[i];
  }
  return removido && salvarLinhasFilaOffline(mantidos);
}

void processarEventosFilaNuvem() {
  static uint32_t ultimaTentativa = 0;
  if (WiFi.status() != WL_CONNECTED || millis() - ultimaTentativa < 30000) return;
  ultimaTentativa = millis();

  const uint16_t total = quantidadeFilaOffline();
  for (uint16_t i = 0; i < total; i++) {
    JsonDocument item;
    if (deserializeJson(item, linhasFilaOffline[i])) continue;
    if (String(item["tipo"] | "") != "evento") continue;
    const String id = item["id"] | "";
    const String corpo = item["corpo"] | "";
    if (id.isEmpty() || corpo.isEmpty()) continue;
    if (!enviarEventoParaNuvem(corpo)) break;
    removerItemFilaOffline(id);
    break;
  }
}

void desligarAtuadores() {
  digitalWrite(PIN_BOMBA, RELE_DESLIGADO);
  digitalWrite(PIN_VALVULA_1, RELE_DESLIGADO);
  digitalWrite(PIN_VALVULA_2, RELE_DESLIGADO);
}

void registrarEvento(const String& evento) {
  ultimoEvento = evento;
  contadorEventos++;
  Serial.println("[EVENTO] " + evento);

  const String id = gerarIdCliente("evento");
  JsonDocument documento;
  documento["client_id"] = id;
  documento["device_id"] = WiFi.macAddress();
  documento["plant_id"] = preferences.getString("plant_id", "");
  documento["evento"] = evento;
  documento["evento_id"] = contadorEventos;
  documento["timestamp"] = static_cast<long>(time(nullptr));
  tm agora;
  if (getLocalTime(&agora, 10)) {
    documento["hora_local"] = agora.tm_hour;
  }
  documento["uptime_ms"] = millis();
  documento["inicio"] = static_cast<long>(ultimoEventoInicio);
  documento["duracao_segundos"] = ultimoEventoDuracao;
  documento["valvula"] = ultimoEventoValvula;
  String corpo;
  serializeJson(documento, corpo);
  // Eventos são enviados imediatamente quando há Internet. Se o backend não
  // estiver disponível, permanecem no LittleFS para reenvio posterior.
  if (!enviarEventoParaNuvem(corpo) && littleFsDisponivel) {
    adicionarItemFilaOffline("evento", id, corpo);
  }
}

bool valvulaValida(uint8_t valvula) {
  return valvula == 1 || valvula == 2;
}

bool iniciarIrrigacao(
  uint8_t valvula,
  uint32_t segundos,
  const String& origem,
  bool manual = false,
  bool desativacaoAutomatica = true,
  bool finalizarPorUmidade = false,
  float alvoUmidadeSolo = 50.0f
) {
  if (!valvulaValida(valvula)) return false;
  // Tambem registra os metadados da tentativa bloqueada, para que o app
  // consiga exibir o horario no historico mesmo sem agua.
  ultimoEventoInicio = time(nullptr);
  ultimoEventoDuracao = segundos;
  ultimoEventoValvula = valvula;
  if (leituras.semAgua) {
    registrarEvento("irrigacao_bloqueada_sem_agua");
    return false;
  }

  desligarAtuadores();
  digitalWrite(valvula == 1 ? PIN_VALVULA_1 : PIN_VALVULA_2, RELE_LIGADO);
  digitalWrite(PIN_BOMBA, RELE_LIGADO);
  irrigacao = {
    true,
    valvula,
    millis(),
    segundos * 1000UL,
    manual,
    desativacaoAutomatica,
    finalizarPorUmidade,
    alvoUmidadeSolo
  };
  registrarEvento(origem + "_iniciada_valvula_" + String(valvula));
  return true;
}

void finalizarIrrigacao(const String& motivo) {
  if (!irrigacao.ativa) return;
  desligarAtuadores();
  irrigacao.ativa = false;
  registrarEvento("irrigacao_finalizada_" + motivo);
}

void cancelarIrrigacao(const String& motivo) {
  if (!irrigacao.ativa) return;
  desligarAtuadores();
  irrigacao.ativa = false;
  registrarEvento("irrigacao_cancelada_" + motivo);
}

void processarSegurancaReservatorio() {
  // O corte dos atuadores usa a leitura bruta para ser imediato. O alerta,
  // porém, só muda após 2 s estáveis para evitar ruído/balanço da boia.
  const bool semAguaBruto = digitalRead(PIN_BOIA) == BOIA_SEM_AGUA;
  if (!boiaInicializada) {
    boiaInicializada = true;
    boiaLeituraAnterior = semAguaBruto;
    inicioMudancaBoia = millis();
  } else if (semAguaBruto != boiaLeituraAnterior) {
    boiaLeituraAnterior = semAguaBruto;
    inicioMudancaBoia = millis();
  }
  if (millis() - inicioMudancaBoia >= INTERVALO_ESTABILIZACAO_BOIA_MS) {
    boiaEstadoEstavel = boiaLeituraAnterior;
  }
  leituras.semAgua = boiaEstadoEstavel;

  if (semAguaBruto && irrigacao.ativa) {
    cancelarIrrigacao("reservatorio_vazio");
  }
  if (boiaEstadoEstavel && !alertaReservatorioAtivo) {
    registrarEvento("reservatorio_sem_agua");
    alertaReservatorioAtivo = true;
  } else if (!boiaEstadoEstavel) {
    alertaReservatorioAtivo = false;
  }
}

uint16_t bmeU16(const uint8_t* dados) {
  return static_cast<uint16_t>(dados[0]) |
      (static_cast<uint16_t>(dados[1]) << 8);
}

int16_t bmeS16(const uint8_t* dados) {
  return static_cast<int16_t>(bmeU16(dados));
}

bool lerBmeBytes(uint8_t registro, uint8_t* destino, size_t quantidade) {
  Wire.beginTransmission(enderecoBme280);
  Wire.write(registro);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(enderecoBme280, static_cast<uint8_t>(quantidade)) != quantidade) {
    return false;
  }
  for (size_t i = 0; i < quantidade; i++) destino[i] = Wire.read();
  return true;
}

void escreverBmeRegistro(uint8_t registro, uint8_t valor) {
  Wire.beginTransmission(enderecoBme280);
  Wire.write(registro);
  Wire.write(valor);
  Wire.endTransmission();
}

bool iniciarBme280() {
  for (const uint8_t endereco : {static_cast<uint8_t>(0x76), static_cast<uint8_t>(0x77)}) {
    enderecoBme280 = endereco;
    uint8_t id = 0;
    if (!lerBmeBytes(REG_BME280_ID, &id, 1) || id != 0x60) continue;

    uint8_t calibracao[26] = {};
    uint8_t calibracaoUmidade[7] = {};
    if (!lerBmeBytes(0x88, calibracao, sizeof(calibracao)) ||
        !lerBmeBytes(0xE1, calibracaoUmidade, sizeof(calibracaoUmidade))) {
      return false;
    }
    bme280T1 = bmeU16(&calibracao[0]);
    bme280T2 = bmeS16(&calibracao[2]);
    bme280T3 = bmeS16(&calibracao[4]);
    bme280P1 = bmeU16(&calibracao[6]);
    bme280P2 = bmeS16(&calibracao[8]);
    bme280P3 = bmeS16(&calibracao[10]);
    bme280P4 = bmeS16(&calibracao[12]);
    bme280P5 = bmeS16(&calibracao[14]);
    bme280P6 = bmeS16(&calibracao[16]);
    bme280P7 = bmeS16(&calibracao[18]);
    bme280P8 = bmeS16(&calibracao[20]);
    bme280P9 = bmeS16(&calibracao[22]);
    bme280H1 = calibracao[25];
    bme280H2 = bmeS16(&calibracaoUmidade[0]);
    bme280H3 = calibracaoUmidade[2];
    bme280H4 = static_cast<int16_t>((calibracaoUmidade[3] << 4) |
        (calibracaoUmidade[4] & 0x0F));
    bme280H5 = static_cast<int16_t>((calibracaoUmidade[5] << 4) |
        (calibracaoUmidade[4] >> 4));
    if (bme280H4 & 0x0800) bme280H4 |= 0xF000;
    if (bme280H5 & 0x0800) bme280H5 |= 0xF000;
    bme280H6 = static_cast<int8_t>(calibracaoUmidade[6]);

    escreverBmeRegistro(REG_BME280_CTRL_HUM, 0x01);
    escreverBmeRegistro(REG_BME280_CONFIG, 0x00);
    // Temperatura, pressao e umidade em oversampling x1, modo normal.
    escreverBmeRegistro(REG_BME280_CTRL_MEAS, 0x27);
    delay(100);
    return true;
  }
  return false;
}

bool lerBme280(float& temperatura, float& pressao, float& umidade) {
  uint8_t dados[8] = {};
  if (!lerBmeBytes(REG_BME280_DATA, dados, sizeof(dados))) return false;
  const int32_t adcP = (static_cast<int32_t>(dados[0]) << 12) |
      (static_cast<int32_t>(dados[1]) << 4) | (dados[2] >> 4);
  const int32_t adcT = (static_cast<int32_t>(dados[3]) << 12) |
      (static_cast<int32_t>(dados[4]) << 4) | (dados[5] >> 4);
  const int32_t adcH = (static_cast<int32_t>(dados[6]) << 8) | dados[7];

  int32_t var1 = ((((adcT >> 3) - (static_cast<int32_t>(bme280T1) << 1))) *
      bme280T2) >> 11;
  int32_t var2 = (((((adcT >> 4) - bme280T1) * ((adcT >> 4) - bme280T1)) >> 12) *
      bme280T3) >> 14;
  bme280TFine = var1 + var2;
  temperatura = ((bme280TFine * 5 + 128) >> 8) / 100.0f;

  int64_t pVar1 = bme280TFine - 128000;
  int64_t pVar2 = pVar1 * pVar1 * bme280P6;
  pVar2 += (pVar1 * bme280P5) << 17;
  pVar2 += static_cast<int64_t>(bme280P4) << 35;
  pVar1 = ((pVar1 * pVar1 * bme280P3) >> 8) +
      ((pVar1 * bme280P2) << 12);
  pVar1 = (((static_cast<int64_t>(1) << 47) + pVar1) * bme280P1) >> 33;
  if (pVar1 == 0) return false;
  int64_t pressaoBruta = 1048576 - adcP;
  pressaoBruta = (((pressaoBruta << 31) - pVar2) * 3125) / pVar1;
  pVar1 = (bme280P9 * (pressaoBruta >> 13) * (pressaoBruta >> 13)) >> 25;
  pVar2 = (bme280P8 * pressaoBruta) >> 19;
  pressaoBruta = ((pressaoBruta + pVar1 + pVar2) >> 8) +
      (static_cast<int64_t>(bme280P7) << 4);
  pressao = pressaoBruta / 256.0f / 100.0f;

  int32_t umidadeBruta = bme280TFine - 76800;
  umidadeBruta = (((((adcH << 14) - (static_cast<int32_t>(bme280H4) << 20) -
      (static_cast<int32_t>(bme280H5) * umidadeBruta)) + 16384) >> 15) *
      (((((((umidadeBruta * static_cast<int32_t>(bme280H6)) >> 10) *
      (((umidadeBruta * static_cast<int32_t>(bme280H3)) >> 11) + 32768)) >> 10) +
      2097152) * bme280H2 + 8192) >> 14));
  umidadeBruta -= ((((umidadeBruta >> 15) * (umidadeBruta >> 15)) >> 7) * bme280H1) >> 4;
  umidade = constrain(umidadeBruta / 1024.0f, 0.0f, 100.0f);
  return true;
}

void escreverRegistroVeml7700(uint8_t registro, uint16_t valor) {
  Wire.beginTransmission(ENDERECO_VEML7700);
  Wire.write(registro);
  Wire.write(valor & 0xFF);
  Wire.write((valor >> 8) & 0xFF);
  Wire.endTransmission();
}

bool iniciarVeml7700() {
  Wire.beginTransmission(ENDERECO_VEML7700);
  if (Wire.endTransmission() != 0) return false;
  // Ganho x1, integracao de 100 ms, sensor ALS ligado.
  escreverRegistroVeml7700(REG_VEML7700_CONFIG, 0x0000);
  delay(120);
  return true;
}

float lerLuminosidadeVeml7700() {
  Wire.beginTransmission(ENDERECO_VEML7700);
  Wire.write(REG_VEML7700_ALS);
  if (Wire.endTransmission(false) != 0) return 0.0f;
  if (Wire.requestFrom(ENDERECO_VEML7700, static_cast<uint8_t>(2)) != 2) {
    return 0.0f;
  }
  const uint16_t bruto = Wire.read() | (Wire.read() << 8);
  // Resolucao do VEML7700 em ganho x1 e IT 100 ms.
  return bruto * 0.0576f;
}

bool horarioDiurno() {
  tm agora;
  return relogioSincronizado && getLocalTime(&agora, 10) &&
      agora.tm_hour >= 5 && agora.tm_hour < 17;
}

void processarAlertasDeSensores() {
  const NotificacaoConfig& notificacoes = configuracao.notificacoes;
  if (!bme280Disponivel) {
    if (!alertaBme280Ativo) registrarEvento("anomalia_sensor_bme280");
    alertaBme280Ativo = true;
  } else if (alertaBme280Ativo) {
    alertaBme280Ativo = false;
  }

  if (!veml7700Disponivel) {
    if (!alertaVeml7700Ativo) registrarEvento("anomalia_sensor_veml7700");
    alertaVeml7700Ativo = true;
  } else if (alertaVeml7700Ativo) {
    alertaVeml7700Ativo = false;
  }

  const float luminosidade = leituras.luminosidade;
  const float percentualLuminosidade =
      constrain(luminosidade / 3775.0f * 100.0f, 0.0f, 100.0f);
  const bool excesso = notificacoes.luminosidadeExcedente &&
      horarioDiurno() && veml7700Disponivel &&
      percentualLuminosidade > notificacoes.limiteLuminosidadeExcedente;
  const float limiteInsuficiente =
      notificacoes.luminosidadeIdeal *
      notificacoes.limiteLuminosidadeInsuficiente / 100.0f;
  const bool insuficiente = notificacoes.luminosidadeInsuficiente &&
      horarioDiurno() && veml7700Disponivel &&
      percentualLuminosidade < limiteInsuficiente;
  const bool termico = notificacoes.estresseTermico && bme280Disponivel &&
      leituras.temperatura >= notificacoes.limiteTermico;
  const bool soloSeco = notificacoes.soloSeco &&
      configuracao.modo == Modo::Manual &&
      leituras.umidadeSolo <= notificacoes.limiteSoloSeco;
  const bool arSeco = notificacoes.arSeco && bme280Disponivel &&
      configuracao.modo == Modo::Manual &&
      leituras.umidadeAr <= notificacoes.limiteArSeco;

  if (excesso && !alertaLuminosidadeExcedenteAtivo) {
    registrarEvento("alerta_luminosidade_excedente");
  }
  if (insuficiente && !alertaLuminosidadeInsuficienteAtivo) {
    registrarEvento("alerta_luminosidade_insuficiente");
  }
  if (termico && !alertaEstresseTermicoAtivo) {
    registrarEvento("alerta_estresse_termico");
  }
  if (soloSeco && !alertaSoloSecoAtivo) {
    registrarEvento("alerta_solo_seco");
  }
  if (arSeco && !alertaArSecoAtivo) {
    registrarEvento("alerta_umidade_ar_baixa");
  }
  alertaLuminosidadeExcedenteAtivo = excesso;
  alertaLuminosidadeInsuficienteAtivo = insuficiente;
  alertaEstresseTermicoAtivo = termico;
  alertaSoloSecoAtivo = soloSeco;
  alertaArSecoAtivo = arSeco;
}

void atualizarSensores() {
  if (millis() - ultimaLeitura < INTERVALO_SENSORES_MS) return;
  ultimaLeitura = millis();

  if (!bme280Disponivel ||
      !lerBme280(leituras.temperatura, leituras.pressao, leituras.umidadeAr)) {
    leituras.temperatura = 0.0f;
    leituras.pressao = 0.0f;
    leituras.umidadeAr = 0.0f;
  }
  // Leituras fisicas: potenciometro/sensor analogico, VEML7700 e boia.
  leituras.umidadeSolo = analogRead(PIN_SOLO) / 4095.0f * 100.0f;
  leituras.luminosidade = veml7700Disponivel ? lerLuminosidadeVeml7700() : 0.0f;
  processarAlertasDeSensores();
}

void salvarConfiguracao() {
  JsonDocument documento;
  documento["modo"] = modoTexto(configuracao.modo);
  documento["intervalo_dias"] = configuracao.intervaloDias;
  documento["finalizar_por_umidade"] = configuracao.finalizarPorUmidade;
  documento["gatilho_umidade_solo"] = configuracao.gatilhoUmidadeSolo;
  documento["alvo_umidade_solo"] = configuracao.alvoUmidadeSolo;
  documento["manual_desativacao_automatica"] = configuracao.manualDesativacaoAutomatica;
  documento["manual_duracao_segundos"] = configuracao.manualDuracaoSegundos;
  documento["manual_tempo_seguranca_segundos"] = configuracao.manualTempoSegurancaSegundos;
  documento["notificacoes"]["luminosidade_excedente"] = configuracao.notificacoes.luminosidadeExcedente;
  documento["notificacoes"]["limite_luminosidade_excedente"] = configuracao.notificacoes.limiteLuminosidadeExcedente;
  documento["notificacoes"]["luminosidade_insuficiente"] = configuracao.notificacoes.luminosidadeInsuficiente;
  documento["notificacoes"]["limite_luminosidade_insuficiente"] = configuracao.notificacoes.limiteLuminosidadeInsuficiente;
  documento["notificacoes"]["luminosidade_ideal"] = configuracao.notificacoes.luminosidadeIdeal;
  documento["notificacoes"]["estresse_termico"] = configuracao.notificacoes.estresseTermico;
  documento["notificacoes"]["limite_termico"] = configuracao.notificacoes.limiteTermico;
  documento["notificacoes"]["solo_seco"] = configuracao.notificacoes.soloSeco;
  documento["notificacoes"]["limite_solo_seco"] = configuracao.notificacoes.limiteSoloSeco;
  documento["notificacoes"]["ar_seco"] = configuracao.notificacoes.arSeco;
  documento["notificacoes"]["limite_ar_seco"] = configuracao.notificacoes.limiteArSeco;
  JsonArray horarios = documento["horarios"].to<JsonArray>();
  for (uint8_t i = 0; i < MAX_HORARIOS; i++) {
    JsonObject item = horarios.add<JsonObject>();
    item["habilitado"] = configuracao.horarios[i].habilitado;
    item["hora"] = configuracao.horarios[i].hora;
    item["minuto"] = configuracao.horarios[i].minuto;
    item["duracao"] = configuracao.horarios[i].duracao;
    item["valvula"] = configuracao.horarios[i].valvula;
    item["finalizar_por_umidade"] = configuracao.horarios[i].finalizarPorUmidade;
    item["gatilho_umidade_solo"] = configuracao.horarios[i].gatilhoUmidadeSolo;
    item["alvo_umidade_solo"] = configuracao.horarios[i].alvoUmidadeSolo;
  }
  String texto;
  serializeJson(documento, texto);
  preferences.putString("config", texto);
}

void carregarConfiguracao() {
  String texto = preferences.getString("config", "");
  if (texto.isEmpty()) return;
  JsonDocument documento;
  if (deserializeJson(documento, texto)) return;
  configuracao.modo = textoModo(documento["modo"] | "inteligente");
  configuracao.intervaloDias = documento["intervalo_dias"] | 1;
  configuracao.finalizarPorUmidade = documento["finalizar_por_umidade"] | false;
  configuracao.gatilhoUmidadeSolo = documento["gatilho_umidade_solo"] | 35.0f;
  configuracao.alvoUmidadeSolo = documento["alvo_umidade_solo"] | 50.0f;
  configuracao.manualDesativacaoAutomatica = documento["manual_desativacao_automatica"] | true;
  configuracao.manualDuracaoSegundos = documento["manual_duracao_segundos"] | 30;
  configuracao.manualTempoSegurancaSegundos = documento["manual_tempo_seguranca_segundos"] | 120;
  JsonObject notificacoes = documento["notificacoes"].as<JsonObject>();
  if (!notificacoes.isNull()) {
    configuracao.notificacoes.luminosidadeExcedente = notificacoes["luminosidade_excedente"] | false;
    configuracao.notificacoes.limiteLuminosidadeExcedente = notificacoes["limite_luminosidade_excedente"] | 80.0f;
    configuracao.notificacoes.luminosidadeInsuficiente = notificacoes["luminosidade_insuficiente"] | false;
    configuracao.notificacoes.limiteLuminosidadeInsuficiente = notificacoes["limite_luminosidade_insuficiente"] | 100.0f;
    configuracao.notificacoes.luminosidadeIdeal = notificacoes["luminosidade_ideal"] | 60.0f;
    configuracao.notificacoes.estresseTermico = notificacoes["estresse_termico"] | false;
    configuracao.notificacoes.limiteTermico = notificacoes["limite_termico"] | 30.0f;
    configuracao.notificacoes.soloSeco = notificacoes["solo_seco"] | false;
    configuracao.notificacoes.limiteSoloSeco = notificacoes["limite_solo_seco"] | 35.0f;
    configuracao.notificacoes.arSeco = notificacoes["ar_seco"] | false;
    configuracao.notificacoes.limiteArSeco = notificacoes["limite_ar_seco"] | 35.0f;
  }
  diaBaseProgramacao = preferences.getInt("dia_base_programacao", -1);
  JsonArray horarios = documento["horarios"].as<JsonArray>();
  uint8_t total = min((size_t)MAX_HORARIOS, horarios.size());
  for (uint8_t i = 0; i < total; i++) {
    JsonObject item = horarios[i];
    configuracao.horarios[i].habilitado = item["habilitado"] | false;
    configuracao.horarios[i].hora = item["hora"] | 8;
    configuracao.horarios[i].minuto = item["minuto"] | 0;
    configuracao.horarios[i].duracao = item["duracao"] | 30;
    configuracao.horarios[i].valvula = item["valvula"] | 1;
    configuracao.horarios[i].finalizarPorUmidade = item["finalizar_por_umidade"] | false;
    configuracao.horarios[i].gatilhoUmidadeSolo = item["gatilho_umidade_solo"] | 35.0f;
    configuracao.horarios[i].alvoUmidadeSolo = item["alvo_umidade_solo"] | 50.0f;
  }
}

void jsonLeituras(JsonObject documento) {
  documento["temperatura"] = leituras.temperatura;
  documento["umidade_ar"] = leituras.umidadeAr;
  documento["pressao"] = leituras.pressao;
  documento["luminosidade"] = leituras.luminosidade;
  documento["umidade_solo"] = leituras.umidadeSolo;
  documento["sem_agua"] = leituras.semAgua;
  documento["sensores_simulados"] = false;
  documento["bme280_ok"] = bme280Disponivel;
  documento["veml7700_ok"] = veml7700Disponivel;
  documento["umidade_solo_simulada"] = false;
  documento["luminosidade_simulada"] = false;
  documento["boia_simulada"] = false;
}

void jsonConfiguracao(JsonDocument& documento) {
  documento["modo"] = modoTexto(configuracao.modo);
  documento["intervalo_dias"] = configuracao.intervaloDias;
  documento["finalizar_por_umidade"] = configuracao.finalizarPorUmidade;
  documento["gatilho_umidade_solo"] = configuracao.gatilhoUmidadeSolo;
  documento["alvo_umidade_solo"] = configuracao.alvoUmidadeSolo;
  documento["manual_desativacao_automatica"] = configuracao.manualDesativacaoAutomatica;
  documento["manual_duracao_segundos"] = configuracao.manualDuracaoSegundos;
  documento["manual_tempo_seguranca_segundos"] = configuracao.manualTempoSegurancaSegundos;
  documento["notificacoes"]["luminosidade_excedente"] = configuracao.notificacoes.luminosidadeExcedente;
  documento["notificacoes"]["limite_luminosidade_excedente"] = configuracao.notificacoes.limiteLuminosidadeExcedente;
  documento["notificacoes"]["luminosidade_insuficiente"] = configuracao.notificacoes.luminosidadeInsuficiente;
  documento["notificacoes"]["limite_luminosidade_insuficiente"] = configuracao.notificacoes.limiteLuminosidadeInsuficiente;
  documento["notificacoes"]["luminosidade_ideal"] = configuracao.notificacoes.luminosidadeIdeal;
  documento["notificacoes"]["estresse_termico"] = configuracao.notificacoes.estresseTermico;
  documento["notificacoes"]["limite_termico"] = configuracao.notificacoes.limiteTermico;
  documento["notificacoes"]["solo_seco"] = configuracao.notificacoes.soloSeco;
  documento["notificacoes"]["limite_solo_seco"] = configuracao.notificacoes.limiteSoloSeco;
  documento["notificacoes"]["ar_seco"] = configuracao.notificacoes.arSeco;
  documento["notificacoes"]["limite_ar_seco"] = configuracao.notificacoes.limiteArSeco;
  JsonArray horarios = documento["horarios"].to<JsonArray>();
  for (uint8_t i = 0; i < MAX_HORARIOS; i++) {
    JsonObject item = horarios.add<JsonObject>();
    item["indice"] = i;
    item["habilitado"] = configuracao.horarios[i].habilitado;
    item["hora"] = configuracao.horarios[i].hora;
    item["minuto"] = configuracao.horarios[i].minuto;
    item["duracao"] = configuracao.horarios[i].duracao;
    item["valvula"] = configuracao.horarios[i].valvula;
    item["finalizar_por_umidade"] = configuracao.horarios[i].finalizarPorUmidade;
    item["gatilho_umidade_solo"] = configuracao.horarios[i].gatilhoUmidadeSolo;
    item["alvo_umidade_solo"] = configuracao.horarios[i].alvoUmidadeSolo;
  }
}

void registrarTelemetriaNaFila() {
  if (!littleFsDisponivel) return;

  const String id = gerarIdCliente("telemetria");
  JsonDocument documento;
  documento["client_id"] = id;
  documento["device_id"] = WiFi.macAddress();
  documento["plant_id"] = preferences.getString("plant_id", "");
  jsonLeituras(documento["sensores"].to<JsonObject>());
  documento["irrigacao_ativa"] = irrigacao.ativa;
  documento["timestamp"] = static_cast<long>(time(nullptr));
  documento["uptime_ms"] = millis();

  String corpo;
  serializeJson(documento, corpo);
  if (adicionarItemFilaOffline("telemetria", id, corpo)) {
    Serial.printf(
      "[FILA] Telemetria salva por ausencia do app. millis=%lu itens=%u\n",
      static_cast<unsigned long>(millis()),
      quantidadeFilaOffline()
    );
  }
}

void processarTelemetriaComAppAusente() {
  if (!appJaSolicitouTelemetria || !littleFsDisponivel) return;
  if (millis() - ultimaRequisicaoTelemetriaApp < INTERVALO_INATIVIDADE_APP_MS) {
    return;
  }
  if (millis() - ultimoRegistroTelemetriaFila < INTERVALO_TELEMETRIA_FILA_MS) {
    return;
  }

  ultimoRegistroTelemetriaFila = millis();
  registrarTelemetriaNaFila();
}

void rotaTelemetria() {
  appJaSolicitouTelemetria = true;
  ultimaRequisicaoTelemetriaApp = millis();
  ultimoRegistroTelemetriaFila = millis();

  JsonDocument documento;
  documento["ok"] = true;
  documento["device_id"] = WiFi.macAddress();
  documento["plant_id"] = preferences.getString("plant_id", "");
  documento["wifi_ssid"] = preferences.getString("ssid", "");
  jsonLeituras(documento["sensores"].to<JsonObject>());
  documento["irrigacao_ativa"] = irrigacao.ativa;
  documento["valvula_ativa"] = irrigacao.valvula;
  documento["modo"] = modoTexto(configuracao.modo);
  documento["ultimo_evento"] = ultimoEvento;
  documento["evento_id"] = contadorEventos;
  documento["ultimo_evento_inicio"] = static_cast<long>(ultimoEventoInicio);
  documento["ultimo_evento_duracao"] = ultimoEventoDuracao;
  documento["ultimo_evento_valvula"] = ultimoEventoValvula;
  documento["fila_offline_itens"] = quantidadeFilaOffline();
  documento["fila_offline_ok"] = littleFsDisponivel;
  responderJson(200, documento);
}

void rotaFilaOffline() {
  if (server.method() == HTTP_GET) {
    uint16_t limite = server.hasArg("limite")
        ? static_cast<uint16_t>(server.arg("limite").toInt())
        : 20;
    limite = constrain(limite, static_cast<uint16_t>(1), static_cast<uint16_t>(50));

    const uint16_t total = quantidadeFilaOffline();
    JsonDocument resposta;
    resposta["ok"] = true;
    resposta["total"] = total;
    resposta["limite"] = limite;
    resposta["mais_itens"] = total > limite;
    JsonArray itens = resposta["itens"].to<JsonArray>();

    const uint16_t quantidade = min(total, limite);
    for (uint16_t i = 0; i < quantidade; i++) {
      JsonDocument item;
      if (deserializeJson(item, linhasFilaOffline[i])) continue;
      JsonObject saida = itens.add<JsonObject>();
      saida["tipo"] = item["tipo"] | "";
      saida["id"] = item["id"] | "";
      // O corpo continua como JSON serializado para preservar exatamente o
      // contrato que o backend/app deve validar antes de confirmar a fila.
      saida["corpo"] = item["corpo"] | "";
    }
    responderJson(200, resposta);
    return;
  }

  JsonDocument documento;
  if (deserializeJson(documento, server.arg("plain"))) {
    responderErro(400, "JSON invalido");
    return;
  }
  JsonArrayConst ids = documento["ids"].as<JsonArrayConst>();
  if (ids.isNull()) {
    responderErro(400, "Informe ids para confirmar");
    return;
  }

  const uint16_t total = quantidadeFilaOffline();
  uint16_t mantidos = 0;
  uint16_t removidos = 0;
  for (uint16_t i = 0; i < total; i++) {
    JsonDocument item;
    const bool itemValido = !deserializeJson(item, linhasFilaOffline[i]);
    const String itemId = item["id"] | "";
    bool confirmado = false;
    if (itemValido) {
      for (JsonVariantConst id : ids) {
        if (itemId == id.as<String>()) {
          confirmado = true;
          break;
        }
      }
    }

    if (confirmado) {
      removidos++;
    } else {
      linhasFilaOffline[mantidos++] = linhasFilaOffline[i];
    }
  }

  if (removidos > 0 && !salvarLinhasFilaOffline(mantidos)) {
    responderErro(500, "Nao foi possivel salvar a fila");
    return;
  }

  JsonDocument resposta;
  resposta["ok"] = true;
  resposta["confirmados"] = removidos;
  resposta["restantes"] = mantidos;
  responderJson(200, resposta);
}

void rotaConfiguracao() {
  if (server.method() == HTTP_GET) {
    JsonDocument documento;
    jsonConfiguracao(documento);
    responderJson(200, documento);
    return;
  }
  JsonDocument documento;
  if (deserializeJson(documento, server.arg("plain"))) {
    responderErro(400, "JSON invalido");
    return;
  }
  if (documento["modo"].is<const char*>()) configuracao.modo = textoModo(documento["modo"]);
  configuracao.intervaloDias = documento["intervalo_dias"] | configuracao.intervaloDias;
  configuracao.finalizarPorUmidade = documento["finalizar_por_umidade"] | configuracao.finalizarPorUmidade;
  configuracao.gatilhoUmidadeSolo = documento["gatilho_umidade_solo"] | configuracao.gatilhoUmidadeSolo;
  configuracao.alvoUmidadeSolo = documento["alvo_umidade_solo"] | configuracao.alvoUmidadeSolo;
  configuracao.manualDesativacaoAutomatica =
      documento["manual_desativacao_automatica"] | configuracao.manualDesativacaoAutomatica;
  configuracao.manualDuracaoSegundos =
      documento["manual_duracao_segundos"] | configuracao.manualDuracaoSegundos;
  configuracao.manualTempoSegurancaSegundos =
      documento["manual_tempo_seguranca_segundos"] | configuracao.manualTempoSegurancaSegundos;
  JsonObject notificacoes = documento["notificacoes"].as<JsonObject>();
  if (!notificacoes.isNull()) {
    configuracao.notificacoes.luminosidadeExcedente = notificacoes["luminosidade_excedente"] | configuracao.notificacoes.luminosidadeExcedente;
    configuracao.notificacoes.limiteLuminosidadeExcedente = notificacoes["limite_luminosidade_excedente"] | configuracao.notificacoes.limiteLuminosidadeExcedente;
    configuracao.notificacoes.luminosidadeInsuficiente = notificacoes["luminosidade_insuficiente"] | configuracao.notificacoes.luminosidadeInsuficiente;
    configuracao.notificacoes.limiteLuminosidadeInsuficiente = notificacoes["limite_luminosidade_insuficiente"] | configuracao.notificacoes.limiteLuminosidadeInsuficiente;
    configuracao.notificacoes.luminosidadeIdeal = notificacoes["luminosidade_ideal"] | configuracao.notificacoes.luminosidadeIdeal;
    configuracao.notificacoes.estresseTermico = notificacoes["estresse_termico"] | configuracao.notificacoes.estresseTermico;
    configuracao.notificacoes.limiteTermico = notificacoes["limite_termico"] | configuracao.notificacoes.limiteTermico;
    configuracao.notificacoes.soloSeco = notificacoes["solo_seco"] | configuracao.notificacoes.soloSeco;
    configuracao.notificacoes.limiteSoloSeco = notificacoes["limite_solo_seco"] | configuracao.notificacoes.limiteSoloSeco;
    configuracao.notificacoes.arSeco = notificacoes["ar_seco"] | configuracao.notificacoes.arSeco;
    configuracao.notificacoes.limiteArSeco = notificacoes["limite_ar_seco"] | configuracao.notificacoes.limiteArSeco;
  }
  JsonArray horarios = documento["horarios"].as<JsonArray>();
  if (!horarios.isNull()) {
    uint8_t total = min((size_t)MAX_HORARIOS, horarios.size());
    for (uint8_t i = 0; i < total; i++) {
      JsonObject item = horarios[i];
      configuracao.horarios[i].habilitado = item["habilitado"] | false;
      configuracao.horarios[i].hora = item["hora"] | 8;
      configuracao.horarios[i].minuto = item["minuto"] | 0;
      configuracao.horarios[i].duracao = item["duracao"] | 30;
      configuracao.horarios[i].valvula = item["valvula"] | 1;
      configuracao.horarios[i].finalizarPorUmidade = item["finalizar_por_umidade"] | false;
      configuracao.horarios[i].gatilhoUmidadeSolo = item["gatilho_umidade_solo"] | 35.0f;
      configuracao.horarios[i].alvoUmidadeSolo = item["alvo_umidade_solo"] | 50.0f;
    }
  }
  // Uma nova configuração pode alterar o horário ainda no mesmo dia.
  // Portanto, o controle diário precisa ser reiniciado para que o horário
  // recém-configurado não seja considerado já executado.
  ultimoHorarioExecutado = 0;
  time_t agora = time(nullptr);
  if (agora >= 100000) {
    diaBaseProgramacao = static_cast<int32_t>(agora / 86400);
    preferences.putInt("dia_base_programacao", diaBaseProgramacao);
  }
  salvarConfiguracao();
  registrarEvento("configuracao_recebida");
  JsonDocument resposta;
  resposta["ok"] = true;
  responderJson(200, resposta);
}

void rotaComando() {
  JsonDocument documento;
  if (deserializeJson(documento, server.arg("plain"))) {
    responderErro(400, "JSON invalido");
    return;
  }
  String acao = documento["acao"] | "";
  if (acao == "emergency_stop") {
    // Parada de emergencia sempre corta fisicamente bomba e valvulas e gera
    // um evento critico, inclusive se o comando chegar sem rega ativa.
    desligarAtuadores();
    irrigacao.ativa = false;
    registrarEvento("irrigacao_cancelada_parada_emergencia");
    JsonDocument resposta; resposta["ok"] = true; responderJson(200, resposta); return;
  }
  if (acao == "parar") {
    finalizarIrrigacao("comando");
    JsonDocument resposta; resposta["ok"] = true; responderJson(200, resposta); return;
  }
  if (acao != "iniciar") { responderErro(400, "Acao deve ser iniciar ou parar"); return; }
  uint8_t valvula = documento["valvula"] | 1;
  uint32_t duracaoInformada = documento["duracao_segundos"] | 0;
  bool desativacaoAutomatica = configuracao.manualDesativacaoAutomatica;
  uint32_t duracao = desativacaoAutomatica
      ? configuracao.manualDuracaoSegundos
      : configuracao.manualTempoSegurancaSegundos;
  if (duracaoInformada > 0) duracao = duracaoInformada;
  if (!iniciarIrrigacao(
        valvula,
        duracao,
        "manual",
        true,
        desativacaoAutomatica
      )) {
    responderErro(409, leituras.semAgua ? "Sem agua no reservatorio" : "Nao foi possivel iniciar");
    return;
  }
  JsonDocument resposta; resposta["ok"] = true; responderJson(200, resposta);
}

void rotaTokenDispositivo() {
  JsonDocument documento;
  if (deserializeJson(documento, server.arg("plain"))) {
    responderErro(400, "JSON invalido");
    return;
  }
  const String token = documento["device_token"] | "";
  const String plantId = documento["plant_id"] | "";
  if (token.isEmpty()) {
    responderErro(400, "device_token obrigatorio");
    return;
  }
  preferences.putString("device_token", token);
  if (!plantId.isEmpty()) preferences.putString("plant_id", plantId);
  JsonDocument resposta;
  resposta["ok"] = true;
  resposta["device_id"] = WiFi.macAddress();
  responderJson(200, resposta);
}

void rotaEventos() {
  JsonDocument documento;
  documento["ultimo_evento"] = ultimoEvento;
  documento["irrigacao_ativa"] = irrigacao.ativa;
  responderJson(200, documento);
}

void rotaReset() {
  preferences.clear();
  desligarAtuadores();
  JsonDocument documento; documento["ok"] = true; documento["mensagem"] = "Configuracao apagada";
  responderJson(200, documento);
  delay(300);
  ESP.restart();
}

void rotaNaoEncontrada() { responderErro(404, "Rota nao encontrada"); }

void iniciarPontoDeAcesso() {
  String sufixo = String((uint32_t)(ESP.getEfuseMac() & 0xFFFF), HEX);
  sufixo.toUpperCase();
  String nome = "Irrigacao_Setup_" + sufixo;
  WiFi.mode(WIFI_AP_STA);
  WiFi.softAP(nome.c_str(), "irrigacao123");
  Serial.println("AP: " + nome);
  Serial.println("Senha: irrigacao123");
  Serial.println("IP do AP: " + WiFi.softAPIP().toString());
}

bool conectarWiFiSalvo() {
  String ssid = preferences.getString("ssid", "");
  String senha = preferences.getString("senha", "");
  if (ssid.isEmpty()) return false;
  WiFi.mode(WIFI_STA);
  WiFi.begin(ssid.c_str(), senha.c_str());
  Serial.print("Conectando ao Wi-Fi");
  uint32_t inicio = millis();
  while (WiFi.status() != WL_CONNECTED && millis() - inicio < 15000) {
    delay(300); Serial.print('.');
  }
  Serial.println();
  if (WiFi.status() != WL_CONNECTED) return false;
  Serial.println("Wi-Fi conectado: " + WiFi.localIP().toString());
  WiFi.setAutoReconnect(true);
  return true;
}

bool sincronizarRelogioNtp() {
  if (WiFi.status() != WL_CONNECTED) return false;
  Serial.println("Sincronizando relogio via NTP...");
  configTime(-3 * 3600, 0, "pool.ntp.org", "time.nist.gov");
  tm agora;
  if (!getLocalTime(&agora, 10000)) {
    Serial.println("Falha ao sincronizar o relogio via NTP");
    return false;
  }
  relogioSincronizado = true;
  ultimaSincronizacaoNtp = millis();
  Serial.printf("Horario sincronizado: %02d/%02d/%04d %02d:%02d:%02d\n",
                agora.tm_mday, agora.tm_mon + 1, agora.tm_year + 1900,
                agora.tm_hour, agora.tm_min, agora.tm_sec);
  return true;
}

void processarConexaoWiFi() {
  const bool conectado = WiFi.status() == WL_CONNECTED;

  if (conectado && !wifiEstavaConectado) {
    wifiEstavaConectado = true;
    Serial.println("Wi-Fi reconectado: " + WiFi.localIP().toString());
    sincronizarRelogioNtp();
  }

  if (conectado) {
    if (millis() - ultimaSincronizacaoNtp >= INTERVALO_RESINCRONIZACAO_NTP_MS) {
      sincronizarRelogioNtp();
    }
    return;
  }

  if (wifiEstavaConectado) {
    wifiEstavaConectado = false;
    Serial.println("Wi-Fi desconectado. O relogio continuara contando ate a reconexao.");
  }

  String ssid = preferences.getString("ssid", "");
  if (ssid.isEmpty() || millis() - ultimaTentativaWiFi < INTERVALO_TENTATIVA_WIFI_MS) return;
  ultimaTentativaWiFi = millis();
  Serial.println("Tentando reconectar ao Wi-Fi...");
  WiFi.reconnect();
}

void iniciarMDNS() {
  if (MDNS.begin("irrigacao-esp32")) {
    MDNS.addService("http", "tcp", 80);
    Serial.println("mDNS ativo: http://irrigacao-esp32.local");
  } else {
    Serial.println("Nao foi possivel iniciar o mDNS");
  }
}

void rotaRedes() {
  int quantidade = WiFi.scanNetworks();
  JsonDocument documento;
  JsonArray redes = documento["redes"].to<JsonArray>();
  for (int i = 0; i < quantidade; i++) {
    JsonObject rede = redes.add<JsonObject>();
    rede["ssid"] = WiFi.SSID(i);
    rede["sinal"] = WiFi.RSSI(i);
    rede["segura"] = WiFi.encryptionType(i) != WIFI_AUTH_OPEN;
  }
  responderJson(200, documento);
}

void rotaSalvarRede() {
  JsonDocument documento;
  if (deserializeJson(documento, server.arg("plain"))) {
    responderErro(400, "JSON invalido"); return;
  }
  String ssid = documento["ssid"] | "";
  if (ssid.isEmpty()) { responderErro(400, "SSID obrigatorio"); return; }
  preferences.putString("ssid", ssid);
  preferences.putString("senha", documento["senha"] | "");
  preferences.putString("plant_id", documento["plant_id"] | "");
  const String deviceToken = documento["device_token"] | "";
  if (!deviceToken.isEmpty()) preferences.putString("device_token", deviceToken);
  JsonDocument resposta; resposta["ok"] = true; resposta["mensagem"] = "Rede salva; reiniciando";
  responderJson(200, resposta);
  delay(500); ESP.restart();
}

void configurarRotas() {
  server.on("/networks", HTTP_GET, rotaRedes);
  server.on("/config", HTTP_POST, rotaSalvarRede);
  server.on("/api/device-token", HTTP_POST, rotaTokenDispositivo);
  server.on("/api/telemetry", HTTP_GET, rotaTelemetria);
  server.on("/api/offline-queue", HTTP_GET, rotaFilaOffline);
  server.on("/api/offline-queue/ack", HTTP_POST, rotaFilaOffline);
  server.on("/api/config", HTTP_GET, rotaConfiguracao);
  server.on("/api/config", HTTP_POST, rotaConfiguracao);
  server.on("/api/command", HTTP_POST, rotaComando);
  server.on("/api/events", HTTP_GET, rotaEventos);
  server.on("/api/reset", HTTP_POST, rotaReset);
  server.onNotFound(rotaNaoEncontrada);
  server.begin();
}

bool horarioPodeExecutar(uint8_t indice, const tm& agora) {
  Horario& horario = configuracao.horarios[indice];
  if (!horario.habilitado || horario.hora != agora.tm_hour || horario.minuto != agora.tm_min) return false;
  const uint32_t diaAtual = static_cast<uint32_t>(time(nullptr) / 86400);
  const uint32_t identificador = diaAtual * MAX_HORARIOS + indice;
  if (identificador == ultimoHorarioExecutado) return false;
  // O horario e consumido na primeira tentativa, mesmo se a rega for
  // bloqueada por falta de agua ou por outra condicao de seguranca.
  ultimoHorarioExecutado = identificador;
  return true;
}

void processarProgramacao() {
  if (irrigacao.ativa || configuracao.modo == Modo::Manual || !relogioSincronizado) return;
  time_t agoraUnix = time(nullptr);
  if (agoraUnix < 100000) return;
  tm agora;
  localtime_r(&agoraUnix, &agora);
  const int32_t diaAtual = static_cast<int32_t>(agoraUnix / 86400);
  if (diaBaseProgramacao < 0) {
    diaBaseProgramacao = diaAtual;
    preferences.putInt("dia_base_programacao", diaBaseProgramacao);
  }
  const uint16_t intervalo = max<uint16_t>(1, configuracao.intervaloDias);
  if (diaAtual < diaBaseProgramacao ||
      (diaAtual - diaBaseProgramacao) % intervalo != 0) return;
  for (uint8_t i = 0; i < MAX_HORARIOS; i++) {
    if (horarioPodeExecutar(i, agora)) {
      Horario& horario = configuracao.horarios[i];
      if (horario.finalizarPorUmidade &&
          leituras.umidadeSolo > horario.gatilhoUmidadeSolo) continue;
      if (iniciarIrrigacao(
            horario.valvula,
            horario.duracao,
            configuracao.modo == Modo::Inteligente ? "inteligente" : "programado",
            false,
            true,
            horario.finalizarPorUmidade,
            horario.alvoUmidadeSolo)) {
        break;
      }
    }
  }
}

void processarIrrigacaoAtiva() {
  if (irrigacao.ativa && !irrigacao.manual && irrigacao.finalizarPorUmidade &&
      leituras.umidadeSolo >= irrigacao.alvoUmidadeSolo) {
    finalizarIrrigacao("por_umidade");
  } else if (irrigacao.ativa && millis() - irrigacao.inicio >= irrigacao.duracao) {
    finalizarIrrigacao(
      irrigacao.manual && !irrigacao.desativacaoAutomatica
          ? "por_seguranca"
          : !irrigacao.manual && irrigacao.finalizarPorUmidade
          ? "por_seguranca_umidade"
          : "tempo_encerrado"
    );
  }
}

void setup() {
  Serial.begin(115200);
  delay(300);
  pinMode(PIN_BOMBA, OUTPUT);
  pinMode(PIN_VALVULA_1, OUTPUT);
  pinMode(PIN_VALVULA_2, OUTPUT);
  pinMode(PIN_SOLO, INPUT);
  pinMode(PIN_BOIA, INPUT_PULLUP);
  desligarAtuadores();

  Wire.begin(PIN_SDA, PIN_SCL);
  Serial.println("I2C iniciado: SDA GPIO21 / SCL GPIO22");
  Serial.println("BME280 esperado em 0x76; VEML7700 esperado em 0x10");
  bme280Disponivel = iniciarBme280();
  Serial.println("BME280: " + String(bme280Disponivel ? "OK" : "NAO ENCONTRADO"));
  veml7700Disponivel = iniciarVeml7700();
  Serial.println("VEML7700: " + String(veml7700Disponivel ? "OK" : "NAO ENCONTRADO"));

  littleFsDisponivel = LittleFS.begin(true);
  Serial.println("LittleFS: " + String(littleFsDisponivel ? "OK" : "FALHA"));
  preferences.begin("irrigacao", false);
  carregarConfiguracao();
  if (conectarWiFiSalvo()) {
    wifiEstavaConectado = true;
    sincronizarRelogioNtp();
  } else {
    iniciarPontoDeAcesso();
  }
  iniciarMDNS();
  configurarRotas();
  Serial.println("Firmware pronto. Sensores fisicos: BME280, VEML7700, solo e boia.");
}

void loop() {
  server.handleClient();
  processarConexaoWiFi();
  atualizarSensores();
  processarSegurancaReservatorio();
  processarIrrigacaoAtiva();
  processarProgramacao();
  processarTelemetriaComAppAusente();
  processarEventosFilaNuvem();
  delay(2);
}
