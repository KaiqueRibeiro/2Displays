# NOTES

Decisões, números medidos e problemas conhecidos. Cada número tem a data, a conexão e as versões do macOS e do OCLP.

## Ambiente

| | Emissor | Receptor |
|---|---|---|
| Máquina | MacBook Air M2 (Mac14,2), 16 GB | iMac Retina 4K 21,5" 2017 (iMac18,2), Intel, AMD Radeon Pro (Polaris) |
| macOS | 27.2.1 (26B131) | 26.7.2 (25G332) via OpenCore Legacy Patcher 3.0.0 |
| Tela | 2560×1664 interna | 4096×2304 ("parece 2048×1152") |
| Rede | Wi-Fi 6, canal 52, 80 MHz, −39 dBm, 1200 Mbps de taxa de link (`en0`) | Wi-Fi 5 (802.11ac, `en1`); firewall do macOS desligado |
| Ferramentas | Command Line Tools com Swift 6.4.2 e SDK macOS 27.2. Sem Xcode. | Só roda os binários |

## Decisões

| Data | Decisão | Por quê |
|---|---|---|
| 2026-11-28 | Swift Package sem Xcode, no lugar do XcodeGen | O Xcode não está instalado e o disco tem ~27 GB livres. As Command Line Tools compilam arm64 e x86_64 e têm o Swift Testing. |
| 2026-11-28 | Assinatura com certificado próprio "TelaExtra Dev", no lugar do Apple Development | A Apple Development pela equipe gratuita exige o Xcode. O certificado próprio também dá identidade estável para Gravação de Tela, Rede Local e Acessibilidade. |
| 2026-11-28 | O projeto fica na Mesa (iCloud), com o build fora | Escolha do dono. O build vai para `~/Library/Caches/TelaExtra/build/<arch>`, e as cópias "nome 2" são conferidas antes de cada merge. |
| 2026-11-28 | Shaders do Metal compilados em tempo de execução | As Command Line Tools não têm o compilador `metal`. |
| 2026-11-28 | O receptor escuta e se anuncia no Bonjour (`_telaextra._tcp`); o emissor procura e conecta | Casa com o "receptor aguardando conexão" da Fase 3. |
| 2026-11-28 | Pareamento (código de 6 dígitos) e TLS-PSK já na Fase 1 | Sem isso, qualquer aparelho da rede poderia se anunciar como receptor e receber a tela. Na Fase 4, o iMac controlaria o MacBook. |
| 2026-11-28 | O receptor decodifica todos os quadros e exibe o mais recente. O descarte acontece no emissor, antes do codificador. | O stream só com P-frames depende do quadro anterior: descartar no receptor corromperia a imagem até o próximo keyframe. |
| 2026-11-29 | TCP sem Nagle (`noDelay`), com keepalive, e sem peer-to-peer (`includePeerToPeer = false`) | Cada mensagem sai na hora. O tráfego passa pelo Wi-Fi da casa ou pelo cabo, nunca pelo AWDL. |
| 2026-11-29 | Os tempos de cada lado vêm do relógio monotônico (`CLOCK_UPTIME_RAW`) e se comparam pelo `ClockSync` (troca ping/pong no estilo NTP, com o menor RTT como referência) | O relógio de parede pode ser ajustado pelo NTP no meio da medição. O atraso de ida usa uma rajada de pings sem carga antes e outra depois de cada vídeo, e interpola a deriva entre as duas. |
| 2026-11-29 | O receptor só conta como sessão a conexão que se apresentou (`hello`) | Conectar por um nome do Bonjour abre várias conexões ao mesmo tempo (IPv6 local e global); as perdedoras fecham logo, sem `hello`. Sem isso, o `net-listen --once` encerrava pela conexão errada. Vale também para o receptor da Fase 1. |
| 2026-11-29 | A `.build` do VS Code é um atalho para `~/Library/Caches/TelaExtra/build/vscode` | A extensão Swift compila dentro da pasta do projeto, que o iCloud sincroniza (já eram 386 MB). O atalho tira o build da sincronização sem depender de o iCloud respeitar o sufixo `.nosync`. |

## Riscos em aberto

1. **Nível do codec em 4096×2304@60.**
   - **HEVC:** 9.437.184 pixels por quadro passa do limite dos níveis 5.x (8.912.896) e exige o nível 6.
   - **H.264:** o quadro cabe no nível 5.2 (36.864 macroblocos), mas a 60 fps são 2.211.840 macroblocos/s contra o limite de 2.073.600.
   - **Risco:** o decodificador de hardware do iMac pode recusar o stream ou cair para software.
   - **Plano B:** duas faixas de 2048×2304, cada uma dentro do nível 5.1, compostas no Metal. As faixas mantêm o 1:1.
   - **Onde se mede:** issue da Fase 0 sobre codec.
2. **Texto colorido com o 4:2:0.** O HEVC Main borra o realce de sintaxe. O iMac não decodifica HEVC 4:4:4 por hardware (Kaby Lake e Polaris não têm RExt). A nitidez vem do modo sem perdas da Fase 2.
3. **Escala do iMac.** Só dá 1:1 em "parece 2048×1152". O receptor precisa detectar o modo e avisar.
4. **Cor.** O monitor virtual usa primárias Display P3/D65, iguais às do painel do iMac, e o receptor não faz conversão de cor. Essa é a condição para o critério pixel a pixel da Fase 2.
5. **API privada `CGVirtualDisplay`.** Pode mudar a cada atualização do macOS. Plano B: adaptador HDMI "dummy" (o Air M2 aceita um só monitor externo físico).
6. **`awdl0`.** O AirDrop e o Controle Universal usam o `awdl0`, que causa picos periódicos de atraso no Wi-Fi. Só medir; não mudar o sistema sem perguntar.
   - **Medido em 2026-11-29 (#2):** mesmo com o Controle Universal desligado, os picos de 200–400 ms vêm cerca de 2 vezes por segundo, e o `awdl0` continua ativo nos dois Macs.
   - Pelo Wi-Fi, metade dos quadros de vídeo chegaria atrasada. Veja "Números medidos".

## Números medidos

### 2026-11-29 · Rede pelo Wi-Fi (#2), MacBook → iMac

- **Conexão:** Wi-Fi 5 GHz da casa, canal 52 (80 MHz). MacBook pelo `en0` (Wi-Fi 6), iMac pelo `en1` (Wi-Fi 5). Os dois Macs se acharam pelo Bonjour, e a conexão foi por IPv6.
- **Versões:** MacBook com macOS 27.2.1 (26B131); iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0; sonda da branch do #2 (o JSON ainda dizia 0.1.0, porque o número da versão sobe no commit de docs).
- **Comando:** `scripts/imac net-listen --once` no iMac e `scripts/probe net-run --json` no MacBook, com os padrões da issue.
  - Ping a 60 Hz por 60 s.
  - Vazão saturada por 10 s.
  - Vídeo simulado a 60 mensagens/s, a 25 e a 50 Mbps, por 20 s cada.
- **`awdl0`:** ativo nos dois Macs nas três rodadas.
- **Processo `UniversalControl`:** rodando nos dois Macs mesmo com o recurso desligado. O estado do Controle Universal abaixo é o que o dono confirmou.
- **Sincronia dos relógios:** erro de até 1,1–1,3 ms em todas as rodadas. A deriva entre os dois relógios foi de menos de 1 ppm.

| | Controle Universal ligado | Controle Universal desligado |
|---|---|---|
| Ping, ida e volta (ms) | mín 2,3 · p50 23 · p95 289 · p99 432 · máx 943 | mín 2,3 · p50 5,6 · p95 229 · p99 418 · máx 723 |
| Amostras acima de 20 ms | 1871 de 3600 (52%) | 1511 de 3600 (42%) |
| Episódios de pico (> 20 ms) | 156 em 60 s, intervalo p50 333 ms | 137 em 60 s, intervalo p50 516 ms (p95 564 ms) |
| Vazão saturada | 104 Mbps | 162 Mbps |
| Vídeo 25 Mbps, atraso de ida (ms) | p50 37 · p95 258 · p99 400 · máx 487 | p50 15 · p95 226 · p99 395 · máx 440 |
| Vídeo 25 Mbps, quadros acima de 33 ms | 612 de 1200 (51%) | 511 de 1200 (43%) |
| Vídeo 50 Mbps, atraso de ida (ms) | p50 37 · p95 367 · p99 520 · máx 667 | p50 33 · p95 324 · p99 673 · máx 812 |
| Vídeo 50 Mbps, quadros acima de 33 ms | 615 de 1200 (51%) | 596 de 1200 (50%) |
| Vídeo, jitter p99 de chegada | 215 ms (25 Mbps), 210 ms (50 Mbps) | 210 ms (25 Mbps), 212 ms (50 Mbps) |

- **Ritmo dos picos com o Controle Universal desligado:** uma segunda rodada só de ping, de 60 s, deu 144 episódios com intervalo p50 486 ms, e 64% dos intervalos ficaram a até 20% dele: **periódico, cerca de 2 por segundo.**
  - Os picos chegaram a 423 ms, e 42% das amostras passaram de 20 ms.
  - É a assinatura conhecida do `awdl0`: o rádio sai do canal da casa em intervalos fixos para atender o AirDrop, o Handoff e o AirPlay.
  - Ainda é hipótese: só se confirma medindo com o `awdl0` parado.
- **Conclusões para a Fase 1:**
  - **O Controle Universal ligado piora tudo:** a mediana do ping fica 4× maior, e a vazão cai um terço. O conflito que o dono pediu para avisar existe.
  - **Mesmo com ele desligado, o Wi-Fi não sustenta vídeo a 60 quadros/s sem travadas.** Metade dos quadros chegaria com mais de 2 quadros de atraso, e os picos de 200–400 ms acontecem duas vezes por segundo.
  - **A vazão (162 Mbps) sobra para 25–50 Mbps.** O problema é o atraso em rajadas, não a banda. Um bitrate menor não resolve.
  - **O que pode resolver**, em ordem do mais certo ao mais incerto:
    1. a ponte Thunderbolt (o cabo);
    2. o `awdl0` parado;
    3. a rede da casa no canal do AWDL (149 ou 44, em vez do 52).

    As três opções mexem no sistema ou no roteador, então ficam para o dono decidir. A medição delas está na issue #6, junto com a Ethernet (o MacBook Air precisa de um adaptador USB-C).
  - **Fila do emissor:** chegou a 4,6 MB a 50 Mbps. O descarte de quadros antes do codificador (decisão de 2026-11-28) é necessário.

### 2026-11-28 · Monitor virtual (#1), MacBook, macOS 27.2.1 (26B131)

- **Comando:** `telaextra-probe display --check --seconds 20 --variant a`.
- **Variante A** (um modo 2048×1152@60 em pontos, `hiDPI = 1`): **funcionou de primeira.** A variante B não foi necessária e fica como reserva.
  - O monitor já aparece no modo **2048×1152 pt / 4096×2304 px @ 60 Hz** (HiDPI): foi o modo inicial, sem precisar trocar.
  - `NSScreen.backingScaleFactor` = 2.
  - Ele entra no arranjo à direita da tela interna, a partir de x = 1710 pt (a largura da tela interna).
  - Aparece logo depois do `initWithDescriptor:` + `applySettings:` (menos de 50 ms na espera da sonda).
  - Some ao liberar o objeto: confirmado pelo `CGGetOnlineDisplayList`.
- **Modos oferecidos:** 24 no total, 15 usáveis no desktop. Os de interesse:
  - 2048×1152 pt / 4096×2304 px (HiDPI);
  - 2048×1152 pt / 2048×1152 px;
  - 4096×2304 pt / 4096×2304 px.
  - Os outros são resoluções menores, de 800×600 a 1920×1080, e as variantes HiDPI delas, que o macOS gera sozinho.
- **Espaço de cor informado:** `kCGColorSpaceSRGB`, apesar das primárias Display P3 no descritor.
  - **Consequência:** os apps desenham em sRGB no monitor virtual. Os bytes capturados são sRGB.
  - **Para a Fase 1:** o receptor deve marcar a `CAMetalLayer` como sRGB, para o iMac (P3) converter na saída. Isso não muda os bytes da textura, que é onde se faz a comparação pixel a pixel da Fase 2.
  - **Em aberto:** conferir na Fase 1 se as primárias são ignoradas de fato ou só o nome do espaço de cor é genérico.
- **Tipos da API privada no 27.2.1:** a largura e a altura do `CGVirtualDisplayMode` são `unsigned int`. O cabeçalho do DeskPad declara `NSUInteger`, o que funciona no arm64 por acaso de registrador.

### 2026-11-28 · Sondas rápidas no MacBook (antes do código)

- **`CGVirtualDisplay`:** as classes `CGVirtualDisplay`, `CGVirtualDisplayDescriptor`, `CGVirtualDisplayMode` e `CGVirtualDisplaySettings` existem no 27.2.1.
  - **Seletores novos** em relação ao cabeçalho do DeskPad:
    - `CGVirtualDisplaySettings`: `isReference`, `refreshDeadline`;
    - `CGVirtualDisplayDescriptor`: `setDisplayInfoValue:forKey:`;
    - `CGVirtualDisplayMode`: `initWithWidth:height:refreshRate:transferFunction:`.
  - **Propriedades de cor** (`redPrimary`, `greenPrimary`, `bluePrimary`, `whitePoint`): também existem.
- **Codificadores em 4096×2304,** pelo `VTCopySupportedPropertyDictionaryForEncoder`:

  | Codec | Pedido | Codificador | Sessão | Chaves de interesse |
  |---|---|---|---|---|
  | HEVC | Hardware obrigatório | `com.apple.videotoolbox.videoencoder.ave.hevc` | Criada, por hardware | `AllowFrameReordering`, `MaxFrameDelayCount`, `MaximumRealTimeFrameRate`, `RealTime`, `ProfileLevel` |
  | HEVC | + `EnableLowLatencyRateControl` | `com.apple.videotoolbox.videoencoder.hevc.rtvc` | Criada | `RequestedMaxEncoderLatency`, `RealTime`, `AllowFrameReordering`, `ProfileLevel` |
  | H.264 | Hardware obrigatório | `com.apple.videotoolbox.videoencoder.ave.avc` | Criada, por hardware | as mesmas do HEVC comum |
  | H.264 | + `EnableLowLatencyRateControl` | `com.apple.videotoolbox.videoencoder.h264.rtvc` | Criada | as mesmas do HEVC de baixa latência |

  - **Conclusão:** o modo de baixa latência vale para o HEVC no M2 com o macOS 27.2.1.
  - **Em aberto:** se ele sustenta 60 fps em 4096×2304 é medido na Fase 0.
  - **Detalhe:** o `rtvc` não responde a `UsingHardwareAcceleratedVideoEncoder`.

## Problemas conhecidos

- **Swift Testing só com as Command Line Tools:** o Swift Build não acha o plugin de macros, que fica em `usr/lib/swift/host/plugins/testing`. Contorno: `-Xswiftc -plugin-path -Xswiftc <CLT>/usr/lib/swift/host/plugins/testing`, que o `scripts/verificar` já passa. O sistema de build antigo (`--build-system native`) nem acha o módulo `Testing`.
- **Permissões do agente:** o Auto Mode recusa que o agente grave o `.claude/settings.json`. Quem instala e muda esse arquivo é o dono.
- **Testes que abrem processos:** a suíte precisa de `.serialized`, e o `ProcessRunner` fecha no pai a ponta de escrita dos pipes.
  - **O que aconteceu:** com testes em paralelo, um filho herdava a ponta de escrita do pipe de outro teste, a leitura nunca recebia o fim de arquivo e o `swift test` travou (2026-11-28).
  - **Proteção:** a espera tem prazo e gera erro, em vez de travar.
- **Testes ponta a ponta de rede:** rodam um de cada vez (`swift test --no-parallel`, no `verificar --e2e`). Em paralelo, a vazão saturada de um teste atrapalharia os tempos medidos pelos outros.
- **Processo `UniversalControl`:** continua rodando com o recurso desligado, nos dois Macs. A sonda informa o processo, e não o ajuste. O ajuste não aparece no `defaults read com.apple.universalcontrol`.
- **Extensão Swift do VS Code:** compila numa `.build/` dentro da pasta do projeto, que é sincronizada pelo iCloud. O `.gitignore` tira a pasta do Git, mas não da sincronização.
  - **Correção (2026-11-29):** a `.build` virou um atalho para `~/Library/Caches/TelaExtra/build/vscode`, e um teste de segurança confere o atalho (veja "Build do VS Code" no `AGENTS.md`).
  - **Cuidado:** se o sistema limpar os caches, o atalho fica quebrado e a extensão não compila. O teste acusa, e um `mkdir -p` da pasta de destino resolve.
  - **Sobra da troca:** o iCloud deixou uma pasta vazia `.build 2` na raiz minutos depois da troca. Ela foi para `_lixeira/raiz/`, e a conferência de cópias "nome 2" passou a olhar pastas também, não só arquivos.

## Depois de atualizar o macOS ou o OCLP

Confira e anote aqui, com a data e as versões:

1. A sonda do monitor virtual (`scripts/probe display --check`): as classes, os seletores, o modo HiDPI 2048×1152 e o `backingScaleFactor`.
2. A sonda de codificação no MacBook: o `hevc.rtvc` ainda existe? E o tempo de codificação?
3. A sonda de decodificação no iMac: ainda é por hardware? E o tempo de decodificação?
4. O `scripts/verificar --e2e` inteiro.
5. A Rede Local e a Gravação de Tela ainda concedidas aos apps (o macOS pode pedir de novo).
