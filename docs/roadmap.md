# Roadmap

Cada item vira uma issue no começo da fase. As fases 1 a 3 são detalhadas depois dos números da Fase 0.

## Fase 0 · Provas de conceito (PoC)

- [x] **0.1.0** · Monitor virtual no macOS 27.2.1: aparece em Ajustes → Monitores em 2048×1152 HiDPI e aceita janelas.
- [x] **0.2.0** · Rede pelo Wi-Fi: os dois Macs se encontram e medem vazão, atraso e jitter, inclusive os picos do `awdl0`.
- [x] **0.3.0** · Codificação no M2 e decodificação por hardware no iMac, em 4096×2304@60 (e o plano B de duas faixas).
- [ ] Rede sem `awdl0` e por cabo (Thunderbolt ou Ethernet), quando o dono decidir (#6).

## Fase 1 · Primeira versão, só vídeo (Alpha)

- [x] **0.4.0** · Apps montados e assinados com o certificado "TelaExtra Dev" (#8).
- [x] **0.5.0** · Monitor virtual → captura (ScreenCaptureKit) → HEVC → TCP → decodificação → tela cheia 1:1 no iMac (#9).
  - HEVC pelo `ave.hevc`, uma faixa de 4096×2304, 25 Mbps, captura em 420v, NV12 e Metal no receptor.
- [x] **0.5.1** · O app passa a se chamar 2Displays: os apps, os identificadores, as pastas e o código (#14).
- [x] **0.6.0** · Pareamento com código de 6 dígitos e TLS com chave pré-compartilhada (#10).
  - TLS 1.2 `ECDHE_PSK_WITH_CHACHA20_POLY1305`, porque o Network.framework não faz PSK no TLS 1.3. A janela de pareamento abre com P no iMac.
- [x] **0.7.0** · Overlay de estatísticas (fps, bitrate, tempos de codificação e decodificação, atraso ponta a ponta) com atalho (#11).
  - Camada AppKit por cima do vídeo, abaixo da barra de menus do MacBook, com S no iMac ou a caixa "Estatísticas no iMac" no MacBook. O último segundo e o máximo de 5 s.

## Fase 2 · Qualidade "quase HDMI" (Beta)

- [x] **0.8.0** · Medir antes de construir (#18): compressão dos pedaços nos dois Macs, rede com TLS, o modo "parece 2560 × 1440" e a auditoria dos retângulos alterados numa sessão real.
- [x] **0.9.0** · Modo sem perdas: pedaços em BGRA com LZ4 sobre a textura persistente do receptor, conferido pixel a pixel na tela real (#19).
  - Células de 64 px, vizinhas juntas por linha, nada descartado; "Modo: Só vídeo / Sem perdas" na janela do MacBook.
  - Junto, a pedido do dono: sempre pelo cabo quando ele estiver ligado, com o Wi-Fi como reserva (#25).
- [x] **0.10.0** · Mais espaço com nitidez: "parece 2560 × 1440" no monitor virtual, com o iMac pixel a pixel (#20, trazido da Fase 3; a sonda da 0.8.0 foi favorável).
  - O monitor virtual oferece 2560 × 1440 (o padrão) e 2048 × 1152; a captura reduz para 4096 × 2304 uma vez, no M2. O iMac fica em "parece 2048 × 1152".
- [ ] **0.11.0** · Modo automático: vídeo no movimento, sem perdas no parado, célula por célula (#21).
- [ ] **0.12.0** · Ajuste fino de atraso e bitrate, medido antes e depois (#22).

## Fase 3 · Uso no dia a dia (Beta → 1.0.0)

- [ ] App de barra de menus: ligar e desligar, resolução (os dois modos vêm da #20), modo, bitrate, interface de rede.
- [ ] Receptor que inicia com o login e aguarda conexão.
- [ ] Reconexão automática, suspensão e despertar, cabo desconectado, keyframe ao reconectar.

## Fase 4 · Teclado e mouse do iMac (opcional, a confirmar com o dono)

- [ ] Input do iMac injetado no MacBook (`CGEvent`), com o cursor local no iMac.
