# Changelog

Todas as mudanças relevantes do TelaExtra ficam aqui.

O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). As versões são `MAIOR.MENOR.CORREÇÃO` numéricas, com o nome da fase à parte.

## [0.4.0] · Alpha · 2026-11-29

Começo da Fase 1.

### Adicionado
- Os apps (#8):
  - **`TelaExtra.app`** (emissor, MacBook, arm64): janela com a versão, para receber o monitor virtual e o vídeo no #9;
  - **`TelaExtra Receptor.app`** (iMac, x86_64): tela cheia preta com "Aguardando conexão do MacBook…". Esc sai da tela cheia, e ⌘Q encerra.
- Modelos de `Info.plist` em `Resources/`:
  - identificadores `local.telaextra.sender` e `local.telaextra.receiver`;
  - macOS 26 no mínimo;
  - Rede Local e Bonjour (`_telaextra._tcp`), com os textos em pt-BR.
- `scripts/empacotar`:
  - monta os apps em release e assina com "TelaExtra Dev";
  - confere a assinatura, a arquitetura e a falta de entitlements;
  - instala no MacBook e no iMac, e roda o autoteste nos dois.
  - O `--check` faz o mesmo com assinatura ad hoc e não instala nada.
- `--self-test` nos apps: cada um confere o próprio `Info.plist` e sai. Dentro dos testes, os apps não abrem janela.
- A versão fica num lugar só (`TelaExtra.version`), usada pela sonda e pelos apps.

### Corrigido
- Um aviso de concorrência no `StreamReceiver` (#3), que só aparecia no build de release.

## [0.3.0] · PoC · 2026-11-29

Fim da Fase 0.

### Adicionado
- Codec sobre o VideoToolbox (#3):
  - **`VideoEncoder`:**
    - HEVC ou H.264, em tempo real e sem reordenação;
    - keyframe só no início ou sob pedido;
    - bitrate configurável e baixa latência opcional;
    - informa o codificador usado;
    - recebe quadros sem esperar a saída do anterior.
  - **`VideoDecoder`:**
    - hardware obrigatório por padrão (`--allow-sw` só para diagnóstico);
    - saída NV12 ou BGRA;
    - erro tratado para dados inválidos;
    - sessão recriada no keyframe seguinte a um erro.
  - **NALs:** separação e junção, e perfil e nível lidos do SPS.
  - **Faixas verticais (plano B):** a divisão e a recomposição.
- Protocolo: as mensagens `videoFrame` e `keyframeRequest` passam a ser usadas. O arquivo de stream (`.tlxv`) é a mesma sequência de mensagens.
- Quadros sintéticos (alvo `SyntheticFrames`): texto de código fictício colorido com CoreText, rolando e depois parado.
- Sonda:
  - **`encode`:** a matriz da issue ou uma configuração;
  - **`decode`:** arquivos ou `--dir`, a 60 fps;
  - **`decode --listen`** (iMac) e **`stream`** (MacBook), ao vivo, com o atraso da captura até o quadro decodificado.
- Testes ponta a ponta com o VideoToolbox real: PSNR, um keyframe só, DTS igual ao PTS, keyframe sob pedido e duas faixas.

### Corrigido
- Os testes que abrem processos não usam mais `waitUntilExit()`, que travava em teste `async`.

### Medido
- **Codificador:** o HEVC comum do M2 sustenta 60 fps em 4096×2304 (17 ms por quadro). Os de baixa latência ficam em 42–53 fps.
- **Decodificador:** o iMac decodifica HEVC nível 6.0 por hardware em cerca de 4 ms. A faixa única basta.
- **Ao vivo pelo Wi-Fi:** da captura ao quadro decodificado, mínimo de 23 ms e mediana de 47 ms. Os picos do `awdl0` chegam a 545 ms.
- Detalhes e a configuração da Fase 1 no `NOTES.md`.

## [0.2.0] · PoC · 2026-11-29

### Adicionado
- Protocolo de mensagens (#2):
  - quadro `magic + versão + tipo + tamanho`, big-endian, com limite de tamanho por tipo, conferido antes de ler o conteúdo;
  - os tipos `hello`, `ping`, `pong`, `stats` e `probeData`, com os da Fase 1 reservados.
- Transporte TCP pelo Network.framework:
  - sem Nagle, com keepalive e sem peer-to-peer (AWDL);
  - anúncio e busca no Bonjour (`_telaextra._tcp`, `role=probe`), ou IP e porta à mão;
  - a interface em uso no relatório (Wi-Fi, cabo).
  - Dentro dos testes: só loopback e nada de Bonjour.
- `ClockSync`: desvio entre os relógios dos dois Macs no estilo NTP, com o menor RTT como referência e a deriva interpolada.
- Estatísticas: p50, p95, p99, máximo, histograma e detecção de picos periódicos (a assinatura do `awdl0`).
- `telaextra-probe net-listen` (iMac) e `net-run` (MacBook):
  - as medições: ping a 60 Hz, vazão saturada e vídeo simulado a 25 e 50 Mbps;
  - o estado do `awdl0` e do processo do Controle Universal dos dois lados;
  - saída em tabela ou em JSON.
- `scripts/imac`: compila para o iMac, envia por `scp` e roda por `ssh imac`.
- Simulados `LoopbackPair` e `ThrottledLink` (normal, lento, travado, queda) para os testes ponta a ponta.

### Corrigido
- Opção sem valor (`--seconds` no fim, por exemplo) agora é erro de uso em todos os comandos da sonda.

### Medido
- Wi-Fi 5 GHz, MacBook → iMac: o Controle Universal ligado piora tudo. Mesmo desligado, os picos de 200–400 ms do `awdl0` vêm duas vezes por segundo (detalhes no `NOTES.md`).

## [0.1.0] · PoC · 2026-11-28

### Adicionado
- Estrutura inicial do projeto:
  - pacote Swift com o módulo comum `TelaExtraKit` (`TestEnvironment`, `Log`);
  - testes de unidade e de segurança, com as conferências estáticas do repositório;
  - o `scripts/verificar`;
  - os documentos do fluxo de trabalho.
- Monitor virtual pela API privada `CGVirtualDisplay` (#1):
  - 4096×2304 pixels, "parece 2048×1152" (HiDPI), 60 Hz, 476×268 mm;
  - as variantes A e B de modos;
  - a remoção garantida ao encerrar, inclusive por Ctrl+C.
- `telaextra-probe display` com `--check` (JSON com modos, escala e cor), `--seconds`, `--variant` e `--dry-run`.
- `scripts/probe`, que compila e roda a sonda, e `scripts/comum.sh`, com as variáveis comuns dos scripts.
- Testes ponta a ponta que rodam o CLI como processo, sem criar monitor.
- Permissões do agente no `.claude/settings.json`.

### Corrigido
- A `.build` da extensão Swift do VS Code saiu da sincronização do iCloud: agora é um atalho para `~/Library/Caches/TelaExtra/build/vscode`. Um teste de segurança confere o atalho.
