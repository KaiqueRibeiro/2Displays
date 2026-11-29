# NOTES

Decisões, números medidos e problemas conhecidos. Cada número tem a data, a conexão e as versões do macOS e do OCLP.

## Ambiente

| | Emissor | Receptor |
|---|---|---|
| Máquina | MacBook Air M2 (Mac14,2), 16 GB | iMac Retina 4K 21,5" 2017 (iMac18,2), Intel, AMD Radeon Pro (Polaris) |
| macOS | 27.2.1 (26B131) | 26.7.2 via OpenCore Legacy Patcher |
| Tela | 2560×1664 interna | 4096×2304 ("parece 2048×1152") |
| Rede | Wi-Fi 6, canal 52, 80 MHz, −39 dBm, 1200 Mbps de taxa de link | Wi-Fi 5 (802.11ac) |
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

## Números medidos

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
- **Extensão Swift do VS Code:** compila numa `.build/` dentro da pasta do projeto, que é sincronizada pelo iCloud. O `.gitignore` tira a pasta do Git, mas não da sincronização.
  - **Correção (2026-11-29):** a `.build` virou um atalho para `~/Library/Caches/TelaExtra/build/vscode`, e um teste de segurança confere o atalho (veja "Build do VS Code" no `AGENTS.md`).
  - **Cuidado:** se o sistema limpar os caches, o atalho fica quebrado e a extensão não compila. O teste acusa, e um `mkdir -p` da pasta de destino resolve.

## Depois de atualizar o macOS ou o OCLP

Confira e anote aqui, com a data e as versões:

1. A sonda do monitor virtual (`scripts/probe display --check`): as classes, os seletores, o modo HiDPI 2048×1152 e o `backingScaleFactor`.
2. A sonda de codificação no MacBook: o `hevc.rtvc` ainda existe? E o tempo de codificação?
3. A sonda de decodificação no iMac: ainda é por hardware? E o tempo de decodificação?
4. O `scripts/verificar --e2e` inteiro.
5. A Rede Local e a Gravação de Tela ainda concedidas aos apps (o macOS pode pedir de novo).
