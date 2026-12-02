# Changelog

Todas as mudanças relevantes do 2Displays ficam aqui. Até a 0.5.0, o app se chamava TelaExtra; as seções antigas guardam o nome da época.

O formato segue o [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/). As versões são `MAIOR.MENOR.CORREÇÃO` numéricas, com o nome da fase à parte.

## [0.10.0] · Beta · 2026-12-02

### Adicionado
- **Mais espaço com nitidez** (#20): o monitor virtual passa a ter o espaço de "parece 2560 × 1440", e o iMac continua pixel a pixel.
  - **No MacBook:** o monitor "2Displays" oferece "parece 2560 × 1440" (o padrão) e "parece 2048 × 1152". A troca é em Ajustes do Sistema → Monitores.
  - **A captura:** em 2560 × 1440, o monitor tem 5120 × 2880 pixels. O MacBook reduz a imagem inteira para os 4096 × 2304 do iMac, uma vez só. Em 2048 × 1152, nada é reduzido.
  - **No iMac:** fica em "parece 2048 × 1152", em que cada pixel do vídeo é um pixel do painel. Antes, com o iMac em "parece 2560 × 1440", a imagem era ampliada e depois reduzida, e borrava.
  - **O protocolo e o receptor não mudam.**
- **Modo sem perdas com a captura reduzida:** os retângulos alterados são lidos de dois jeitos, em pixels da captura e em pixels do monitor. Um pedaço mudado nunca espera a varredura por causa da escala.
- **`session-report`:**
  - mostra o modo do monitor virtual em cada trecho da sessão;
  - com a captura reduzida, diz em que unidade vêm os retângulos.
- **Sonda:** `display --check` confere, por padrão, o monitor do app.

## [0.9.0] · Beta · 2026-12-02

### Adicionado
- **Modo sem perdas** (#19): com a tela parada, o iMac mostra exatamente os bytes da tela do MacBook. Acaba o borrão de cor do texto colorido.
  - **Na janela do MacBook:** "Modo: Só vídeo / Sem perdas". Vale na próxima conexão e fica lembrado entre as aberturas.
  - **O "Só vídeo" continua sendo o caminho de antes**, intacto.
  - **Como funciona:**
    - o MacBook captura em BGRA e guarda uma cópia do que o iMac tem;
    - compara célula por célula (64 px), guiado pelos retângulos do ScreenCaptureKit e por uma varredura de fundo;
    - manda só as células que mudaram, juntas por linha e comprimidas com LZ4 (cor sólida em 4 bytes, ou brutas quando não comprimem).
  - **No iMac:** os pedaços vão numa textura que guarda a tela inteira, aplicados na ordem de chegada. A textura aparece quando muda.
  - **Rede cheia:** nada é descartado. O MacBook espera e manda depois os pixels mais novos.
  - **Conferência pixel a pixel:** com a tela parada, o MacBook manda um hash por célula, e o iMac lê a sua textura de volta e compara. O resultado fica no resumo da sessão.
  - **Limite:** rolagens e vídeos ficam lentos (cerca de 15 quadros por segundo com a tela 4K inteira mudando). O modo automático (0.11.0) resolve isso.
- **Protocolo:**
  - `tileUpdate` (18) passa a valer, com até 4 MB por mensagem;
  - `verify` (20) e `verifyResult` (21) são novos;
  - o combinado ganha o modo e o tamanho da célula. Um app da versão anterior se recusa com a mensagem "instale a mesma versão nos dois Macs".
- **Sonda:**
  - `session-send --lossless` faz a sessão sem perdas entre os dois Macs, com quadros sintéticos e a conferência no fim;
  - o `session-listen` aplica os pedaços na GPU do iMac, fora da tela.
- **`session-report`:** mostra o modo e as conferências pixel a pixel.
- **Sempre pelo cabo quando ele estiver ligado** (#25): com um cabo de rede direto entre os dois Macs, a sessão vai por ele, mesmo com o Wi-Fi ligado para a internet.
  - **Que cabos contam:** Ethernet, inclusive por adaptador USB-C, e a ponte Thunderbolt.
  - **Como acha o iMac:** procura pelo próprio cabo e conecta preso a ele.
  - **Se o iMac não aparecer ou não responder pelo cabo**, a conexão vai pelo Wi-Fi, e a janela avisa.
  - **Uma recusa do iMac não volta pelo Wi-Fi:** ocupado ou outra versão continua sendo a resposta.
  - **A janela do MacBook diz por onde conectou:** "pelo cabo (en7)" ou "pelo Wi-Fi (en0)".
  - **Sonda:** `net-run` e `session-send` ganham `--via cabo`.

### Corrigido
- **O modo sem perdas não cai mais com "o outro lado fechou a conexão"** (#19, achado na rodada 2).
  - **Causa:** o tempo "captura → saída" do segundo ficava um pouco negativo (até −10 ms), e o iMac recusava as estatísticas do painel e fechava a sessão.
  - **Agora:** os atrasos podem ser negativos, dentro de uma faixa plausível. O MacBook não manda um segundo que o iMac recusaria; o painel só perde aquele segundo.

## [0.8.0] · Beta · 2026-11-30

Primeira versão da Fase 2 (qualidade "quase HDMI"): mede antes de construir o modo sem perdas. Nada muda no que o iMac mostra.

### Adicionado
- **O emissor registra o que muda na tela** (#18), em cada segundo do resumo da sessão. São só números, nenhum pixel:
  - os retângulos alterados que o ScreenCaptureKit informa;
  - as células de 64 px que eles cobrem;
  - uma auditoria: a cada 10 quadros, dois quadros seguidos são comparados byte a byte. Ela mostra se os retângulos esquecem mudanças, se estão em pontos ou em pixels, e se a tela parada repete os bytes.
- **`session-report`:** mostra essas mudanças e quantos MB/s o modo sem perdas teria de mandar antes de comprimir.
- **Sonda `lossless-bench`:** mede, no Mac em que roda:
  - a compressão de pedaços de 64, 128 e 256 px (LZ4 e LZFSE) com todos os núcleos;
  - a volta, conferida byte a byte;
  - o envio à GPU;
  - a conversão BGRA → 420v;
  - a leitura de uma superfície BGRA.
- **`net-listen` e `net-run --tls`:** a mesma medição de rede sobre TLS 1.2, com uma chave pública de medição. Ela não protege nada e os apps nunca a usam; um teste de segurança confere isso.
- **Monitor virtual:** a variante C da sonda (`display --variant c`), "parece 2560 × 1440" sobre 5120×2880 pixels.
- **Compressão dos pedaços (`TileCompression`):** fica no módulo comum, para o modo sem perdas (#19). Ela confere o tamanho exato na volta e recusa o pedaço que descomprime em mais ou em menos.

## [0.7.0] · Alpha · 2026-11-30

### Adicionado
- **Painel de estatísticas no iMac** (#11): uma caixa escura no canto superior esquerdo, por cima do vídeo, com os números de cada segundo:
  - **quadros por segundo** capturados e enviados no MacBook, recebidos, decodificados e mostrados no iMac;
  - **bitrate;**
  - **tempos:** codificar, decodificar, até chegar ao iMac (p95) e até a tela (p50 e p95);
  - **descartes e keyframes;**
  - **a rede em uso** ("Wi-Fi (en0)", "cabo (en5)").
  - Cada linha mostra o último segundo e o máximo dos últimos 5 s, para os picos do Wi-Fi aparecerem.
  - **Como ligar:**
    - a tecla **S** no iMac, durante a conexão;
    - ou a caixa **Estatísticas no iMac** na janela do MacBook, que fica lembrada entre as aberturas do app.
  - **A imagem do vídeo não muda:** o painel é uma camada à parte, e o macOS junta as duas na saída.
  - **Sem dado pessoal:** só números e o tipo de rede. Nada de nomes nem de endereços.
- **Protocolo:** o MacBook manda os números de cada segundo ao iMac (`senderStats`) e o pedido de mostrar ou esconder o painel (`overlay`). O iMac confere os números e só aceita as duas mensagens dentro de uma sessão.
- **Resumo da sessão:** cada segundo passa a contar os keyframes enviados.
- **Sonda:** `overlay-preview` desenha o painel fora da tela, com números fictícios, sobre um quadro sintético de código, e grava um PNG.
- **Posição do painel:** fica abaixo da barra de menus do MacBook, que aparece no vídeo, em qualquer modo de tela do iMac.

### Corrigido
- **Desconectar no MacBook:** às vezes, o iMac mostrava "Conexão encerrada: erro de rede: Broken pipe" em vez de "Conexão encerrada pelo MacBook.". Era o mesmo fechamento normal, visto quando o iMac ainda mandava uma confirmação.

## [0.6.0] · Alpha · 2026-11-30

### Adicionado
- **Pareamento com código de 6 dígitos** (#10): só o iMac pareado recebe a tela do MacBook.
  - **No iMac:** a tecla **P** na tela de espera abre o pareamento por 2 minutos. O código aparece grande, com o nome do MacBook que pediu.
  - **No MacBook:** com um iMac ainda não pareado, o botão é **Parear**. Depois, você digita o código do iMac. O campo usa o mesmo formato da tela do iMac ("000 000"). No sexto dígito, o pareamento conclui e o MacBook conecta sozinho: o monitor estendido aparece. Com o pareamento aberto no iMac, o botão vira **Parear** mesmo com um pareamento guardado, para parear de novo.
  - **Proteção:**
    - os dois Macs trocam chaves (ECDH P-256) com compromisso antes da revelação, e o código sai dessa troca;
    - alguém no meio tem uma chance em um milhão por tentativa;
    - a chave de 256 bits nunca vem do código.
  - **Limites:** um pareamento por janela, até 3 tentativas, e um par por Mac. Parear de novo substitui o anterior.
  - **Onde fica a chave:** no Keychain de cada Mac, sem sincronizar com o iCloud, e é lida uma vez por abertura do app. Ela nunca vai para log, mensagem ou resumo.
  - **Pedido do Keychain:** depois de cada atualização dos apps, o macOS pede a senha das chaves uma vez por Mac. Com "Permitir Sempre", não pergunta mais até a atualização seguinte.
- **Sessão cifrada:**
  - toda sessão usa TLS 1.2 com a chave do pareamento e a suíte `ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`, que soma uma troca nova por sessão (sigilo futuro);
  - um MacBook sem a chave não passa do handshake.
- **Receptor:** a tela de espera diz com qual MacBook ele está pareado.

### Mudado
- **TLS 1.2, e não 1.3:** o Network.framework não aceita chave pré-compartilhada no TLS 1.3. Os detalhes estão no `NOTES.md`.

## [0.5.1] · Alpha · 2026-11-30

### Mudado
- **O app passa a se chamar 2Displays** (#14), como o repositório e a pasta do projeto. Nada muda no funcionamento.
  - **Os apps:** `2Displays.app` no MacBook e `2Displays Receptor.app` no iMac. O monitor virtual aparece como "2Displays" em Ajustes do Sistema → Monitores.
  - **Identificadores:** `local.2displays.sender` e `local.2displays.receiver`. Com eles, o macOS pede de novo, uma vez, a Gravação de Tela e a Rede Local.
  - **Rede:** o serviço do Bonjour passa a ser `_2displays._tcp`, e o protocolo começa com `2DSP`. Um app antigo e um novo não se enxergam.
  - **Pastas:** `~/Library/Caches/2Displays/` no MacBook e `~/2Displays/` no iMac. Os resumos das sessões e os arquivos da sonda foram junto.
  - **Sonda:** `2displays-probe`.
  - **Código:** os módulos `TwoDisplaysKit`, `TwoDisplaysSenderCore` e `TwoDisplaysReceiverCore`. Um nome no Swift não pode começar com número.
  - **O certificado continua "TelaExtra Dev":** ele só aparece na assinatura.
- **`scripts/empacotar`:**
  - na primeira instalação com o nome novo, manda os apps antigos (`TelaExtra.app` e `TelaExtra Receptor.app`) para o Lixo de cada Mac;
  - recusa instalar também com algum deles aberto.

## [0.5.0] · Alpha · 2026-11-30

### Adicionado
- **O vídeo do monitor virtual no iMac** (#9): monitor virtual → ScreenCaptureKit → HEVC → TCP → decodificação por hardware → Metal em tela cheia, pixel a pixel.
- **Emissor (`TelaExtra.app`):**
  - **Janela:**
    - lista os receptores da rede pelo nome e conecta só ao escolhido;
    - mostra o estado e, a cada segundo, os quadros, o bitrate, o atraso até a tela do iMac e os descartes.
  - **Ao conectar:** cria o monitor virtual "TelaExtra" e o captura em 4096×2304 a 60 fps, em 420v, com o cursor.
  - **Ao desconectar ou encerrar:** desliga o monitor virtual e salva o resumo da sessão, com os números de cada segundo, em `~/Library/Caches/TelaExtra/sessoes/`.
  - **Descarte antes do codificador:** com quadros demais dentro dele, ou bytes demais ainda sem confirmação do receptor.
  - **Keyframe:** atende ao pedido do receptor no quadro seguinte.
- **Receptor (`TelaExtra Receptor.app`):**
  - se anuncia na rede com o nome do iMac e aceita uma sessão por vez;
  - decodifica todos os quadros e mostra o mais recente a cada vsync, com o shader NV12 → RGB (BT.709) numa `CAMetalLayer` sRGB;
  - avisa quando o iMac não está em "parece 2048 × 1152" (a imagem sai redimensionada);
  - mantém a tela do iMac acesa durante a sessão e volta à espera quando ela acaba.
- **Protocolo:**
  - o combinado de vídeo no `hello` (codec, tamanho, faixas, fps) e o motivo da recusa;
  - o `frameAck`: o receptor confirma cada quadro ao chegar;
  - os relatórios da sessão, com o momento em que cada quadro apareceu na tela.
  - Quadros fora do combinado fecham a conexão antes de decodificar.
- **Sonda:**
  - **`render`:** o Metal do receptor fora da tela, com quadros sintéticos ou um stream;
  - **`session-listen` e `session-send`:** a sessão dos apps entre os dois Macs, com quadros sintéticos e sem tocar nas telas;
  - **`session-report`:** lê o resumo de uma sessão (por padrão, o mais recente) e mostra:
    - o atraso mais frequente e a distribuição dele, segundo a segundo;
    - os segundos com travada;
  - **`encode --input bgra|420v`.**

### Mudado
- **`scripts/empacotar`:** recusa instalar enquanto o emissor estiver aberto no MacBook ou o receptor no iMac. Instalando por cima, o app aberto continuaria com a versão anterior.

### Medido
- **Entrada do codificador:** com 420v, a codificação 4K fica uns 5 ms mais curta que com BGRA. A captura usa 420v.
- **Metal do iMac (AMD Radeon Polaris, OCLP):**
  - o shader dá 38 dB contra a origem;
  - os quadros decodificados por hardware vão direto para a textura.
- **Sessão sintética 4K pelo Wi-Fi:** 1171 de 1200 quadros enviados e decodificados, com 29 descartados antes do codificador. Da captura ao quadro desenhado: mínimo de 31 ms e mediana de 63 ms. Os picos do `awdl0` continuam nos p95.
- **Sessões reais, da captura à tela do iMac:**

  | | Wi-Fi nos dois Macs (10 min) | iMac no cabo do roteador (3,5 min) | iMac no cabo, Wi-Fi do MacBook calmo (2 min) |
  |---|---|---|---|
  | Atraso, mediana / p95 | 65 / 244 ms | 61 / 74 ms | 62–66 / 68–71 ms |
  | Descartados pela rede | 18% | 0,9% | menos de 1% |
  | Decodificados que foram à tela | 68% | 68% | 94–98% |
- Detalhes no `NOTES.md`.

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
