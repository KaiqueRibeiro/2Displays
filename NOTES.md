# NOTES

Decisões, números medidos e problemas conhecidos. Cada número tem a data, a conexão e as versões do macOS e do OCLP.

## Ambiente

| | Emissor | Receptor |
|---|---|---|
| Máquina | MacBook Air M2 (Mac14,2), 16 GB | iMac Retina 4K 21,5" 2017 (iMac18,2), Intel, AMD Radeon Pro (Polaris) |
| macOS | 27.2.1 (26B131) | 26.7.2 (25G332) via OpenCore Legacy Patcher 3.0.0 |
| Tela | 2560×1664 interna | 4096×2304; o padrão é "parece 2048×1152", e em 2026-11-30 estava em "parece 2304×1296" |
| Rede | Wi-Fi 6, canal 52, 80 MHz, −39 dBm, 1200 Mbps de taxa de link (`en0`). Ponte Thunderbolt (`bridge0`) sem uso. | Ethernet de 1 Gbit/s ligada ao roteador (`en0`, desde 2026-11-30 às 02:35) e Wi-Fi 5 (802.11ac, `en1`), as duas ativas. Ponte Thunderbolt (`bridge0`) sem uso. Firewall do macOS desligado. |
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
| 2026-11-29 | Apps assinados com "TelaExtra Dev" (raiz autoassinada, 10 anos), sem entitlements e sem runtime endurecido | O macOS lembra a Gravação de Tela e a Rede Local pela identidade do app. A validade longa evita trocar de identidade, e com ela as permissões, a cada ano. O TelaExtra não pede nada que precise de entitlement (sem sandbox). |
| 2026-11-29 | A versão fica só em `TelaExtra.version`; os `Info.plist` são modelos com `__VERSION__` | Um lugar só. O `scripts/empacotar` preenche os modelos, e um teste de unidade confere que nenhum modelo tem a versão escrita à mão. |
| 2026-11-29 | Fase 1 com HEVC Main pelo codificador comum (`ave.hevc`), uma faixa de 4096×2304 (nível 6.0), 25 Mbps iniciais | Medido no #3: é o único que sustenta 60 fps no M2, com 17 ms de codificação. O iMac decodifica o nível 6.0 por hardware em 4 ms. O `rtvc` de baixa latência fica em 42–49 fps. |
| 2026-11-29 | Os quadros vão ao codificador a 60 Hz sem esperar a saída do anterior | Esperando cada quadro, a vazão fica presa à latência: 34–40 fps. Sem esperar, o `ave.hevc` sustenta 60 fps com até 5 quadros dentro dele. |
| 2026-11-29 | O arquivo de stream (`.tlxv`) é a mesma sequência de mensagens `videoFrame` do fio | O mesmo leitor serve aos arquivos do `decode` e ao vivo. Os arquivos ficam em `~/Library/Caches/TelaExtra/probe/` e nunca entram no Git (`.gitignore` e teste de higiene). |
| 2026-11-29 | O decodificador recria a sessão no keyframe seguinte a um erro do VideoToolbox | Lixo no stream não pode deixar o receptor travado. O teste de fuzz confere que um keyframe volta a decodificar. |
| 2026-11-29 | TCP sem Nagle (`noDelay`), com keepalive, e sem peer-to-peer (`includePeerToPeer = false`) | Cada mensagem sai na hora. O tráfego passa pelo Wi-Fi da casa ou pelo cabo, nunca pelo AWDL. |
| 2026-11-29 | Os tempos de cada lado vêm do relógio monotônico (`CLOCK_UPTIME_RAW`) e se comparam pelo `ClockSync` (troca ping/pong no estilo NTP, com o menor RTT como referência) | O relógio de parede pode ser ajustado pelo NTP no meio da medição. O atraso de ida usa uma rajada de pings sem carga antes e outra depois de cada vídeo, e interpola a deriva entre as duas. |
| 2026-11-29 | O receptor só conta como sessão a conexão que se apresentou (`hello`) | Conectar por um nome do Bonjour abre várias conexões ao mesmo tempo (IPv6 local e global); as perdedoras fecham logo, sem `hello`. Sem isso, o `net-listen --once` encerrava pela conexão errada. Vale também para o receptor da Fase 1. |
| 2026-11-29 | A captura sai do ScreenCaptureKit em 420v (BT.709, faixa de vídeo) e vai ao codificador como está | Medido no #9: com 420v, a codificação 4K fica uns 5 ms mais curta que com BGRA (p50 25 contra 30 ms, nas mesmas condições). A conversão passa para a GPU, dentro do ScreenCaptureKit. |
| 2026-11-29 | A cor é BT.709 em todo o caminho: a matriz da captura, a do codificador (com as primárias) e a do shader. A `CAMetalLayer` do receptor é marcada sRGB | O monitor virtual informa sRGB (#1). O shader só converte Y′CbCr em R′G′B′; a conversão para o P3 do painel fica com o macOS, na saída. Os bytes da textura ficam os decodificados. |
| 2026-11-29 | A fila do descarte é medida pelos bytes que o receptor ainda não confirmou (`frameAck`, um por quadro, ao chegar) | O `bytesInFlight` do Network.framework só vê o que ainda não foi para o kernel. O buffer do TCP no kernel guarda megabytes: num teste com a rede travada por 2 s, a fila medida ficou em 0 e nada foi descartado. |
| 2026-11-29 | Descarte antes do codificador com 3 quadros dentro dele ou com mais de 100 ms do bitrate sem confirmação (no mínimo 256 KiB) | A 17 ms por quadro, 3 quadros já são dois períodos de atraso. Os 100 ms seguram um pico de Wi-Fi sem empilhar imagens velhas. Um keyframe 4K passa sozinho do limite, e os quadros seguintes esperam a confirmação dele. |
| 2026-11-29 | O `hello` do emissor leva o combinado de vídeo (codec, tamanho, faixas, fps). O receptor responde com o mesmo combinado ou com o motivo da recusa | Qualquer coisa fora do combinado fecha a conexão antes de decodificar: outro codec, outras faixas, um retângulo fora do quadro, parâmetros do codec para uma imagem maior, vídeo antes do `hello` ou um segundo `hello`. Até o pareamento (#10), qualquer aparelho da rede pode conectar. |
| 2026-11-29 | O receptor aceita uma sessão por vez, uma faixa só e no máximo 4096×2304. Ele escuta na porta 47813 (ou numa livre) e se anuncia com `role=receiver` | Uma tela, um emissor. As duas faixas do plano B continuam na sonda. |
| 2026-11-29 | O emissor só conecta ao receptor escolhido pelo nome na janela, e nunca a dois com o mesmo nome | Até o pareamento (#10), qualquer aparelho da rede pode se anunciar como receptor. |
| 2026-11-29 | O receptor mostra o quadro mais novo a cada vsync (display link) e informa ao emissor quando ele chegou à tela | O atraso medido vai da captura (o horário em que o quadro chegou ao monitor virtual, dado pelo ScreenCaptureKit) até a tela do iMac. |
| 2026-11-29 | O resumo de cada sessão do app vai para `~/Library/Caches/TelaExtra/sessoes/` em JSON | Os números da tela real saem do uso, não de um teste à parte. Fica fora do projeto, como os streams. |
| 2026-11-30 | O resumo de cada sessão guarda também cada segundo (os números da janela do emissor), e o `telaextra-probe session-report` lê o resumo: a faixa mais frequente do atraso, a distribuição e os segundos com travada | Na rodada do roteiro, não deu para acompanhar a linha que muda a cada segundo. Lidos depois, os segundos respondem à mesma pergunta sem ninguém olhar a janela. |
| 2026-11-30 | Um segundo "trava" quando teve descarte antes do codificador ou p95 da captura à tela acima de 150 ms | Os dois são o que o dono vê como salto: quadros que nunca saem, ou uma imagem que chega bem depois. 150 ms é mais que o dobro do p50 medido. |
| 2026-11-30 | O receptor relata a cada 0,5 s, e o emissor fecha o segundo a cada 1 s | Com os dois em 1 s, os relógios se desencontram: numa sessão de 31 s, 6 segundos ficaram sem relatório. Com 0,5 s, nenhum. |
| 2026-11-30 | O resumo é gravado no próprio fim da sessão, antes de o app responder ao ⌘Q | Antes, a gravação dependia da ordem de duas tarefas na thread principal, e o app podia fechar antes de gravar. |
| 2026-11-30 | O `scripts/empacotar` recusa instalar (código 5) com o emissor aberto no MacBook ou o receptor aberto no iMac, antes de compilar | Instalando por cima, o processo aberto continua com o código anterior. Na rodada 3 do #9, a sessão usou o emissor antigo sem ninguém perceber. |
| 2026-11-30 | Um reset vindo do outro lado (`ECONNRESET`) é o outro lado fechando, como o fechamento normal | Confirmações, pongs e relatórios não param. Quem fecha com mensagens ainda por ler manda um reset em vez do fechamento normal, e encerrar o app também. Num teste de 8 rodadas, 4 terminaram assim, e o iMac mostraria "erro de rede" depois de um **Desconectar**. Esperar o fechamento educado não resolveria o ⌘Q, em que o app sai na hora. |
| 2026-11-30 | A sessão dos apps usa TLS 1.2 com a chave do pareamento e só a suíte `ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` (0xCCAC), no lugar do TLS 1.3 previsto (#10) | O Network.framework não faz o handshake do TLS 1.3 com chave pré-compartilhada (-9858). A suíte 0xCCAC soma um ECDHE por sessão: uma chave que vaze depois não abre sessões gravadas. Medido em "Números". |
| 2026-11-30 | Pareamento: troca ECDH P-256 com compromisso (o MacBook manda H(chave ‖ nonce) antes de ver a chave do iMac); o código de 6 dígitos e a chave saem do segredo por HKDF, com a transcrição inteira como sal; provas HMAC no fim | Sem o compromisso, quem ficasse no meio poderia gerar chaves até achar códigos iguais nos dois lados. Com ele, cada tentativa tem 1 chance em 10⁶. A chave nunca vem do código, então quem só escuta não aprende nada. |
| 2026-11-30 | O iMac só aceita parear depois que o dono aperta P: 2 minutos, uma tentativa de cada vez, até 3, e um pareamento | O código protege o MacBook (ele fala com o iMac que mostra o código), mas qualquer aparelho da rede também o calcularia. A janela impede outro aparelho de parear com o iMac fora desse momento. |
| 2026-11-30 | Um par por Mac. Parear de novo substitui o anterior, e a escuta de vídeo volta com a chave nova: na mesma porta, se estiver livre, ou noutra, que o Bonjour anuncia. Com o pareamento aberto no iMac, o MacBook oferece Parear mesmo já pareado | Uma tela, um MacBook. Desfazer o pareamento pela janela fica para a Fase 3. As escutas não reusam endereço: com o reuso ligado em todas, escutas de testes diferentes caíram na mesma porta e trocaram conexões. |
| 2026-11-30 | No sexto dígito do código, o MacBook pareia e conecta sozinho. O iMac reabre a escuta de vídeo com a chave nova **antes** de mandar o "concluído", e o MacBook tenta conectar até 4 vezes, com 1 s entre as tentativas, se a falha for passageira (nunca depois de uma recusa do iMac) | Pedido do dono: digitar o código e já ver o monitor estendido. Sem a ordem no iMac, o MacBook encontraria a escuta antiga. As novas tentativas cobrem o Bonjour ainda apontando para ela por um instante. O aviso atrasado do fim de uma tentativa que falhou não desmonta a tentativa seguinte. |
| 2026-11-30 | A chave fica no Keychain de login de cada Mac (`local.2displays.pairing-key`), sem sincronizar com o iCloud, e é lida uma vez por abertura do app (`CachingPairingStore`). O identificador do Mac, que vai no TXT do Bonjour do receptor, fica nas preferências do app | Na rodada 3 do roteiro, o macOS pediu a senha das chaves sem parar nos dois Macs, mesmo com "Permitir Sempre". Os apps liam o Keychain a cada atualização da janela, e cada leitura de um item gravado por outra build pede permissão: os apps são assinados com um certificado próprio, sem equipe da Apple, e o acesso fica preso à build. Com uma leitura por abertura e um item só (o identificador não é segredo), sobra no máximo um pedido por Mac depois de cada build nova. Os itens das primeiras builds da 0.6.0 (`local.2displays.pairing` e `local.2displays.device`) não são mais lidos, então nunca mais perguntam. Os testes usam um cofre em memória, e o Keychain real é recusado neles. |
| 2026-11-30 | O app passa a se chamar 2Displays (0.5.1, #14) em tudo, menos no certificado "TelaExtra Dev". No Swift, os nomes são `TwoDisplays…`; o Bonjour é `_2displays._tcp`, e o magic do protocolo, `2DSP`. As pastas são `~/Library/Caches/2Displays/` e `~/2Displays/` no iMac | Pedido do dono: o mesmo nome do repositório e da pasta. Um nome no Swift não pode começar com número. O certificado só aparece na assinatura, e trocá-lo pediria um certificado novo. As entradas anteriores deste arquivo guardam os nomes e os caminhos da época. |
| 2026-11-30 | O painel de estatísticas (#11) é uma vista AppKit por cima da `CAMetalLayer` do vídeo, e não um desenho dentro do quadro do Metal | A imagem do vídeo nunca é tocada, por construção: o critério pixel a pixel da Fase 2 continua valendo com o painel ligado. O texto sai nítido pelo próprio macOS, que junta as camadas na saída. |
| 2026-11-30 | O MacBook manda ao iMac, a cada segundo, os mesmos números da janela dele (`senderStats`, tipo 33, JSON de até 4 KiB) e a interface em uso. O iMac soma os dele: quadros recebidos, decodificados e mostrados no último segundo, e o tempo de decodificação. Cada linha mostra o último segundo e o máximo dos últimos 5 s | Os picos do Wi-Fi duram uma fração de segundo: só o último segundo os esconderia no instante seguinte. O iMac guarda só os últimos 5 segundos do MacBook. Os números chegam conferidos (finitos, sem negativos, contagens de até 100 mil) e só valem dentro de uma sessão; fora do formato, a conexão fecha. |
| 2026-11-30 | O painel liga com S no iMac ou com a caixa "Estatísticas no iMac" no MacBook (`overlay`, tipo 34). A caixa fica lembrada nas preferências do app e, marcada, liga o painel no começo de cada sessão. Desmarcada, não manda nada no começo | O dono escolhe de qualquer um dos lados. Mandar "esconder" no começo de cada sessão desfaria o S apertado no iMac. |
| 2026-11-30 | O painel fica abaixo da barra de menus do MacBook, que está no vídeo: 40 pontos do monitor virtual, na escala em que o iMac mostra o vídeo, e mais 20 de margem (60 pontos em "parece 2048 × 1152", 70 em "parece 2560 × 1440") | Pedido do dono na rodada 1: no canto, o painel escondia a barra de menus. A barra tem 24 pontos numa tela sem entalhe e 37 nas com entalhe; os 40 cobrem as duas. Em outro modo do iMac, a barra aparece maior ou menor, e o painel acompanha. |
| 2026-11-30 | Um "Broken pipe" (`EPIPE`) ao fechar também é o outro lado fechando, como o reset | É o mesmo fechamento visto por uma escrita: o iMac ainda mandava uma confirmação ou um relatório quando o fechamento do MacBook chegou. Nos testes de 8 rodadas de **Desconectar**, apareceu 2 vezes em 7 execuções no dia do #11, e o iMac mostraria "erro de rede" depois de um **Desconectar** comum. Uma rede que cai dá tempo esgotado ou rede inalcançável, nunca `EPIPE`. |
| 2026-11-30 | O fundo do painel tem 85% de opacidade | Na prévia fora da tela (`overlay-preview`), com 62% o código colorido de baixo atravessava a caixa e atrapalhava a leitura dos números. |
| 2026-11-30 | Fase 2 em cinco versões, na ordem: medir (0.8.0, #18), sem perdas (0.9.0, #19), mais espaço com nitidez (0.10.0, #20, só com a sonda favorável), automático (0.11.0, #21), ajuste fino (0.12.0, #22) | Os riscos primeiro, como na Fase 0. O dono trouxe o item de resolução da Fase 3 para cá. Com o iMac em "parece 2560 × 1440", a imagem é ampliada e reduzida, e esse borrão é do tamanho do que o modo sem perdas tira. |
| 2026-11-30 | O emissor não confia só nos retângulos alterados do ScreenCaptureKit. O modo sem perdas (#19) guarda o que o iMac tem e manda o que difere | A Apple não documenta se os retângulos vêm em pontos ou pixels, a que quadro se referem, nem se incluem o cursor. A auditoria da 0.8.0 mede isso no uso real: compara um par de quadros seguidos a cada 10, byte a byte, em células de 64 px. |
| 2026-11-30 | Pedaços sem perdas: LZ4 bruto (`COMPRESSION_LZ4_RAW`), cada pedaço comprimido sozinho, com cor sólida em 4 bytes e o pedaço bruto quando não comprime | Medido na 0.8.0: no código sintético, o LZ4 dá 13–16× e comprime um quadro 4K em 4,5–10 ms no M2. O LZFSE dá 17–33×, mas leva 2 a 4 vezes mais. Com o Wi-Fi calmo sobram ~820 Mbit/s, então banda não é o limite; o tempo é. |
| 2026-11-30 | O modo sem perdas (#19) compara a tela em células de 64 px. As células alteradas vizinhas na mesma linha vão juntas, num pedaço só | Na sessão auditada, os retângulos do ScreenCaptureKit cobriram 52% da tela por quadro, quando só 11% mudou. Comparar célula por célula corta ~4,8× os bytes, e células pequenas cortam mais. Juntar as vizinhas evita o custo de muitas cópias pequenas no iMac (2.304 cópias de 64 px levam 26 ms, 144 de 256 px levam 7,5 ms) e melhora a compressão. |
| 2026-11-30 | Na volta, cada pedaço tem uma folga própria depois dele, e cada thread tem o seu buffer de trabalho do Compression | Medido na 0.8.0: o decodificador escreve no byte extra da conferência de tamanho. Com os pedaços colados, esse byte era o primeiro do vizinho, escrito por outra thread, e a ida e volta saiu errada. Sem buffer de trabalho, o Compression aloca e zera um a cada pedaço (~200 MB/s). |
| 2026-11-30 | A sonda de rede ganhou `--tls` com uma chave fixa e pública, derivada de um texto: não protege nada, e um teste de segurança garante que os apps nunca a usam | Os dois lados da medição, em dois Macs, precisam da mesma chave. Uma chave aleatória teria de ser impressa ou passada na linha de comando. |
| 2026-12-01 | Modo sem perdas (#19): o MacBook guarda uma cópia exata do que o iMac tem e compara as células candidatas (as que os retângulos cobrem, mais uma fatia de varredura por atualização: a tela inteira a cada 36) com ela. Quando a tela para por 150 ms, varre tudo uma vez | A sessão auditada da 0.8.0 mostrou que os retângulos quase não esquecem mudanças, mas esquecem algumas, e cobrem 4,8× mais que o que mudou. Comparar com a cópia corta os bytes e corrige o que foi esquecido. |
| 2026-12-01 | Nenhum pedaço sem perdas é descartado. Com mais de 1 MB sem confirmação, os quadros esperam numa caixa que guarda só o mais novo (e os retângulos de todos), e a próxima atualização leva o iMac direto a ele | Um pedaço depende do que o iMac já tem: descartá-lo deixaria a tela errada até a próxima mudança daquela célula. Os quadros pulados viram "descartados pela rede" no resumo, mas nada se perde. |
| 2026-12-01 | No iMac, os pedaços vão para uma fila ordenada (`LosslessInbox`), e não para o "mais novo" do vídeo. A cada vsync, todos são aplicados na textura persistente, em ordem, numa fila só do Metal, e a textura aparece quando uma captura inteira chegou. Com mais de 256 MB parados na fila, ela é esvaziada e o iMac pede a tela inteira de novo | Cada pedaço se apoia nos anteriores. O limite protege a memória se a tela parar de esvaziar a fila (o app escondido, por exemplo). |
| 2026-12-01 | A conferência pixel a pixel usa um hash por célula (FNV-1a de 8 em 8 bytes), feito pelo MacBook sobre a sua cópia e pelo iMac sobre a textura lida de volta, 1 s depois que a tela parou e tudo foi confirmado | O critério da Fase 2 conferido na tela real (Polaris com OCLP), e não só nos testes. O hash só serve para achar diferença: não protege nada. |
| 2026-12-01 | Um app de outra versão se recusa com uma mensagem clara ("instale a mesma versão nos dois Macs"), sem mudar a versão do protocolo | Um receptor anterior à 0.9.0 devolve o combinado sem os campos novos; o emissor reconhece isso. Os arquivos `.tlxv` antigos continuam legíveis. |
| 2026-12-01 | Com um cabo ativo (Ethernet, adaptador USB-C ou ponte Thunderbolt, lido das interfaces do sistema), o MacBook procura o iMac pelo Bonjour só pelo cabo, por até 2 s, e conecta presa à interface em que o achou, com o Wi-Fi e o celular proibidos e 4 s de prazo. Se o iMac não aparecer ou não responder pelo cabo, vai por qualquer caminho e avisa na janela. Uma recusa do iMac não é tentada de novo pelo Wi-Fi (#25) | Pedido do dono, que passou a testar com o cabo direto entre os dois Macs e o Wi-Fi ligado nos dois para a internet. Na primeira versão, o app foi pelo Wi-Fi, por dois motivos achados no cabo de verdade: (1) o caminho padrão do sistema é o da internet, e um cabo sem roteador (só 169.254) nunca aparece nele; (2) o endereço que o Bonjour entrega vem preso à interface em que achou o serviço, e com o Wi-Fi proibido a conexão nunca abria. Nada depende do cabo: sem ele, tudo é como antes. Mudar de caminho no meio da sessão fica para a Fase 3. |
| 2026-12-02 | Nas estatísticas do painel (`senderStats`), os atrasos podem ser negativos, finitos e entre −1 milhão e 1 bilhão de ms. Contagens, tempo, bitrate, fila e incerteza do relógio continuam ≥ 0. O MacBook confere os números antes de mandar e, se o iMac fosse recusá-los, não manda aquele segundo | Na rodada 2 da 0.9.0, duas sessões sem perdas pelo cabo caíram com "o outro lado fechou a conexão". O iMac recusou o segundo ("número inválido") e fechou: o tempo "captura → saída" chegou a −8,3 e −10,3 ms. O horário de exibição que o ScreenCaptureKit dá ao quadro pode vir alguns ms depois da entrega, e montar os pedaços sem perdas leva só uns 2 ms. No vídeo, o mínimo foi −1,4 ms, mas o p50 do segundo nunca ficou negativo. O painel não vale uma sessão. |
| 2026-12-02 | O monitor virtual do app é o da variante c: "parece 2560 × 1440" (5120 × 2880) primeiro, que é o padrão, e "parece 2048 × 1152". A captura é sempre 4096 × 2304: o ScreenCaptureKit pega o monitor inteiro na resolução máxima e o reduz uma vez, no M2 (`captureResolution = .best`, `scalesToFit`). O iMac fica em "parece 2048 × 1152" (#20) | O dono prefere o maior espaço. Com o iMac em "parece 2560 × 1440", a imagem era ampliada no iMac e reduzida de novo no painel; agora a única redução é no M2, a mesma que o macOS faz num monitor em modo "parece". Os identificadores do monitor não mudam: o macOS mantém o arranjo, e a sonda mostrou que ele nasce em 2560. O protocolo e o receptor ficam iguais. |
| 2026-12-02 | Com a captura reduzida, o sem perdas lê os retângulos alterados de dois jeitos, em pixels da captura e em pixels do monitor (×0,8), com 2 px de folga, e compara as células das duas leituras. A auditoria ganha a leitura "pixels do monitor" (#20) | A Apple não diz em que espaço vêm os retângulos quando a captura é reduzida. Uma célula a mais custa uma comparação de memória no M2, nunca banda; uma a menos esperaria a varredura (até 36 atualizações). A primeira sessão real diz qual leitura vale, e a outra pode sair depois. |
| 2026-11-29 | A `.build` do VS Code é um atalho para `~/Library/Caches/TelaExtra/build/vscode` | A extensão Swift compila dentro da pasta do projeto, que o iCloud sincroniza (já eram 386 MB). O atalho tira o build da sincronização sem depender de o iCloud respeitar o sufixo `.nosync`. |

## Riscos em aberto

1. **Nível do codec em 4096×2304@60.**
   - **HEVC:** 9.437.184 pixels por quadro passa do limite dos níveis 5.x (8.912.896) e exige o nível 6.
   - **H.264:** o quadro cabe no nível 5.2 (36.864 macroblocos), mas a 60 fps são 2.211.840 macroblocos/s contra o limite de 2.073.600.
   - **Risco:** o decodificador de hardware do iMac pode recusar o stream ou cair para software.
   - **Plano B:** duas faixas de 2048×2304, cada uma dentro do nível 5.1, compostas no Metal. As faixas mantêm o 1:1.
   - **Medido em 2026-11-29 (#3): não se confirmou para o HEVC.**
     - O `ave.hevc` declara nível 6.0 em 4096×2304, e o iMac decodifica por hardware em cerca de 4 ms. O plano B fica de reserva.
     - O H.264 em 4096×2304 nem codifica no M2.
2. **Texto colorido com o 4:2:0.** O HEVC Main borra o realce de sintaxe. O iMac não decodifica HEVC 4:4:4 por hardware (Kaby Lake e Polaris não têm RExt). A nitidez vem do modo sem perdas da Fase 2.
3. **Escala do iMac.** Só dá 1:1 em "parece 2048×1152". Desde o #9, o receptor confere o modo a cada sessão e mostra um aviso no iMac quando ele é outro.
   - **Na primeira sessão real (2026-11-30):** o iMac estava em "parece 2304 × 1296" (4608 × 2592 de fundo, reduzido para o painel). O receptor registrou "1:1 false", e a imagem foi redimensionada duas vezes.
   - **Desde a 0.10.0 (#20):** o espaço maior vem do monitor virtual ("parece 2560 × 1440", reduzido uma vez no M2), e o iMac fica em "parece 2048 × 1152".
4. **Cor.** O monitor virtual usa primárias Display P3/D65, iguais às do painel do iMac, e o receptor não faz conversão de cor. Essa é a condição para o critério pixel a pixel da Fase 2.
5. **API privada `CGVirtualDisplay`.** Pode mudar a cada atualização do macOS. Plano B: adaptador HDMI "dummy" (o Air M2 aceita um só monitor externo físico).
6. **`awdl0`.** O AirDrop e o Controle Universal usam o `awdl0`, que causa picos periódicos de atraso no Wi-Fi. Só medir; não mudar o sistema sem perguntar.
   - **Medido em 2026-11-29 (#2):** mesmo com o Controle Universal desligado, os picos de 200–400 ms vêm cerca de 2 vezes por segundo, e o `awdl0` continua ativo nos dois Macs.
   - Pelo Wi-Fi, metade dos quadros de vídeo chegaria atrasada. Veja "Números medidos".
   - **Com o iMac no cabo (2026-11-30, #18):** o Wi-Fi do MacBook alterna entre trechos calmos (ping p50 2,6 ms, sem picos, ~820 Mbit/s) e trechos com picos (p95 218 ms, ~176 Mbit/s), com o `awdl0` ativo nos dois.

## Números medidos

### 2026-12-02 · Monitor virtual do app em "parece 2560 × 1440" (#20)

- **Versões:** sonda da branch do #20, MacBook com macOS 27.2.1 (26B131).
- **`display --check`** (agora com o monitor do app por padrão, 20 s):
  - nasceu direto em 2560 × 1440 pontos sobre 5120 × 2880 pixels, HiDPI, escala 2 no AppKit, sRGB;
  - o "parece 2048 × 1152" (4096 × 2304) aparece na lista, ao lado dos modos que o próprio macOS acrescenta;
  - sumiu na hora ao encerrar, com a tela do MacBook acesa.
- **A sessão real ainda não rodou:** o roteiro da 0.10.0 traz a primeira, e o `session-report` dela diz em que unidade vêm os retângulos com a captura reduzida.

### 2026-12-02 · Rodada 3 da 0.9.0: uso real do modo sem perdas pelo cabo direto (#19)

- **Montagem e versões:** as mesmas da rodada 2, com a correção do atraso negativo.
- **Sessão sem perdas de 114 s,** com digitação, rolagem, janelas e menus. Terminou no MacBook, sem queda.
- **Pixel a pixel com a tela parada:** 7 conferências, as 7 exatas, nenhuma célula diferente. É o critério da Fase 2 conferido na tela real do iMac (Polaris com OCLP).
- **Nos segundos de movimento contínuo** (uns 37 dos 114 s):
  - mudava de um quarto a mais da metade da tela a cada quadro, pela auditoria;
  - o cabo levou 700–830 Mbit/s, perto do limite de 940;
  - a captura até a tela ficou entre 75 e mais de 150 ms (p50 do segundo; 13 s acima de 150), contra 61–63 ms no "Só vídeo";
  - a caixa do MacBook juntou até 48 capturas por segundo, sem perder nada.
- **No total:** captura até a tela com p50 de 95 ms e p95 de 165 ms. 39% dos segundos contam como travada no `session-report`, porque nele a caixa juntando capturas conta como descarte.
- **Sem erro nos logs dos dois Macs.** O MacBook não precisou deixar de mandar nenhum segundo do painel.
- **O dono:** "bem mais lenta, com travadas constantes"; o resto do roteiro passou.
- **Conclusão:**
  - com o movimento contínuo, os pixels sem perdas não cabem no gigabit, e o atraso sobe;
  - é o limite previsto do "Sem perdas" puro. O modo automático (0.11.0, #21) manda o movimento como vídeo e só o que parou sem perdas.

### 2026-12-02 · Rodada 2 da 0.9.0: sessões reais pelo cabo direto (#19, #25)

- **Versões:** apps da 0.9.0 em release, MacBook com macOS 27.2.1 (26B131), iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0. Cabo direto (`en7` no MacBook), o Wi-Fi ligado nos dois para a internet.
- **Todas as sessões foram pelo cabo**, como a janela disse.
- **Só vídeo** (`session-report`, três sessões de 187 a 399 s, uso misto):
  - captura até a tela, p50 61–63 ms e p95 73–76 ms, como pelo Wi-Fi na 0.7.0 (59–66 ms);
  - captura até a chegada ao iMac, p95 23 ms, e nenhum segundo com p95 acima de 50 ms. Pelo Wi-Fi, os picos de 200–400 ms vinham cerca de 2 vezes por segundo (#2);
  - descartes em 5% dos segundos no máximo, de 1 a 5 quadros.
  - **Conclusão:** o cabo tira os picos da rede, mas o p50 não muda. Os ~40 ms que sobram estão no iMac, do quadro decodificado até a tela, como já se sabia (0.12.0).
- **Sem perdas:** duas sessões, de 17 e 3 s, caíram pelo atraso negativo (ver as decisões). Na de 17 s, com a tela mudando o tempo todo:
  - ~51 mensagens de pedaços por segundo, 520 Mbit/s, fila de até 20 MB;
  - captura até a tela, p50 71 ms, e p95 do segundo com mediana de 104 ms;
  - 247 quadros pulados pela caixa do MacBook (nada se perde: a próxima atualização leva os pixels mais novos).
  - Nenhuma conferência pixel a pixel: as duas caíram antes de a tela parar.

### 2026-12-01 · Cabo de rede direto entre os dois Macs (#25, #6)

- **Montagem:**
  - MacBook com adaptador USB-C → Gigabit Ethernet (`en7`) e iMac com a Ethernet própria (`en0`), ligados direto, sem roteador;
  - os dois a 1000baseT, cada um com o seu endereço autoatribuído (169.254.x.x);
  - o Wi-Fi continua ligado nos dois para a internet, e o `awdl0` continua ativo.
- **`net-run --via cabo`:**
  - ping p50 0,8 ms, p95 1,0–1,1 ms, máximo de 1,4 a 17 ms, sem nenhum pico acima de 20 ms;
  - vazão de 941 Mbit/s pelo IP e de 928 Mbit/s pelo Bonjour preso ao cabo, o limite do gigabit.
- **`session-send --via cabo --lossless`** (4096×2304, emissor em debug):
  - ~17 atualizações da tela inteira por segundo, contra ~4 pelo Wi-Fi com o mesmo build;
  - captura até a tela: p50 94 ms, p95 108 ms;
  - conferência pixel a pixel exata.
  - **Por que mais rápido:** com o cabo respondendo em menos de 1 ms, o orçamento de 1 MB sem confirmação se esvazia na hora.
- **Conclusão:** pelo cabo, os picos do Wi-Fi somem do caminho do vídeo, e sobra banda para o modo sem perdas.

### 2026-12-01 · Modo sem perdas entre os dois Macs, quadros sintéticos (#19)

- **Versões:** sonda da branch do #19, MacBook com macOS 27.2.1 (26B131), iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0.
- **Condições:**
  - `session-send --lossless --seconds 10`, 4096×2304, MacBook pelo Wi-Fi e iMac pelo cabo;
  - os primeiros 5 s rolam, mudando a tela inteira a cada quadro, e os 5 s seguintes ficam parados;
  - o iMac aplica os pedaços na GPU (Polaris) e lê a textura de volta para conferir.
- **Emissor em release** (como no app):
  - ~15 atualizações da tela inteira por segundo durante a rolagem, ~300 Mbit/s;
  - montar os pedaços: p50 38 ms;
  - captura até a tela: p50 83 ms, p95 113 ms;
  - **conferência:** 1 de 1 exata, nenhuma célula diferente.
- **Emissor em debug** (a sonda de sempre): ~4 atualizações por segundo, captura até a tela p50 166 ms. A diferença é só do build.
- **Conclusão:**
  - a rede não é o limite: 2,9 MB por atualização chegaram em ~28 ms;
  - o limite é montar e comprimir a tela inteira;
  - no uso comum, as mudanças são pequenas (24% dos segundos com menos de 1 MB/s bruto, #18).

### 2026-11-30 · Medições para o modo sem perdas (#18)

- **Versões:** sonda da branch do #18 (build de debug; a compressão é a do sistema), MacBook com macOS 27.2.1 (26B131), iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0.
- **`lossless-bench`**: quadro sintético de código 4096×2304 (37,7 MB em BGRA), 8 threads, p50 de 5 repetições. Em 64 px, 668 dos 2304 pedaços são de cor sólida.

  | Mac | Codec | Pedaço | Taxa | Comprimir | Voltar | Enviar à GPU |
  |---|---|---|---|---|---|---|
  | M2 | LZ4 | 64 / 128 / 256 | 12,8 / 14,5 / 15,7× | 10,5 / 7,7 / 4,5 ms | 1,2 / 1,2 / 1,1 ms | 11,0 / 6,0 / 1,6 ms |
  | M2 | LZFSE | 64 / 128 / 256 | 17,3 / 21,7 / 33,1× | 30,5 / 21,4 / 18,7 ms | 3,5 / 1,7 / 1,3 ms | 6,9 / 4,1 / 2,1 ms |
  | iMac | LZ4 | 64 / 128 / 256 | 12,6 / 14,4 / 15,5× | 16,0 / 10,0 / 7,7 ms | 3,7 / 5,2 / 4,2 ms | 26,4 / 10,1 / 7,5 ms |
  | iMac | LZFSE | 64 / 128 / 256 | 17,3 / 21,7 / 33,0× | 58,7 / 44,1 / 35,2 ms | 6,6 / 4,6 / 4,3 ms | 26,4 / 14,3 / 8,4 ms |

  - **Ruído aleatório** (o pior caso): o LZ4 não comprime (todo pedaço vai bruto); o LZFSE dá 1,2×, porque o alfa é constante.
  - **Um pedaço de 64 px para a GPU:** 0,1 ms nos dois Macs.
  - **BGRA → 420v do quadro inteiro:** p50 3,6 ms e p95 5,9 ms no M2. No iMac, p50 2,3 ms e p95 23,5 ms.
  - **Ler o quadro BGRA pela CPU:** 1,3 ms no M2 e 4,1 ms no iMac.
  - **No iMac, o envio à GPU pesa mais com pedaços pequenos:** 2304 cópias levam 26 ms, e 144 levam 7,5 ms.
- **Rede, MacBook (Wi-Fi `en0`) até o iMac (cabo), sem TLS e com TLS** (`net-run --tls`):
  - **Com o Wi-Fi calmo:**
    - **Vazão:** 823 Mbit/s sem TLS e 819 Mbit/s com TLS.
    - **Ping:** p50 de 2,6 ms, sem nenhum pico acima de 20 ms em 10 s.
    - **Vídeo simulado a 100 Mbit/s:** atraso de ida de 4,1 ms no p50.
  - **Num trecho com picos:** em outra rodada com TLS, minutos antes, a vazão caiu para 176 Mbit/s, e o ping teve p95 de 218 ms (27 picos em 10 s). O vídeo simulado a 100 Mbit/s teve p50 de 57 ms. Os picos são do Wi-Fi, não do TLS.
  - **TLS no loopback do iMac:** 2957 Mbit/s, com a mesma CPU cifrando e decifrando. O TLS não é o gargalo.
  - **Estado dos dois Macs:** `awdl0` ativo e o processo do Controle Universal rodando, nas duas rodadas.
- **Monitor virtual "parece 2560 × 1440"** (`display --check --variant c`): o macOS aceitou o modo.
  - 2560×1440 pontos sobre 5120×2880 pixels, HiDPI ativo, escala 2 no AppKit, sRGB.
  - O "parece 2048 × 1152" também aparece na lista.
  - **Remoção:** com a tela do MacBook dormindo, o monitor levou menos de 1 minuto para sumir depois de encerrado, e não os 5 s que a sonda espera. Veja "Problemas conhecidos".
  - **Conclusão:** a resolução (#20) é viável.
- **Sessão real auditada** (rodada 1 da 0.8.0, `scripts/probe session-report`):
  - **Condições:**
    - 909 s pelo Wi-Fi do MacBook, com o iMac no cabo;
    - uso misto: coisas rodando e um tempo parado;
    - terminou no iMac.
  - **Vídeo, igual às rodadas anteriores (a auditoria não pesou):**
    - 35.586 quadros capturados, 40 descartados pela rede;
    - 98% dos que chegaram ao iMac foram para a tela;
    - captura até a tela: p50 63 ms, p95 74 ms;
    - 17 segundos com travada.
  - **Os retângulos estão em pixels:**
    - em 3.558 pares comparados byte a byte, esqueceram 125 células;
    - lidos como pontos, esqueceriam 73.181;
    - a escala informada é 2.
  - **Os retângulos são grosseiros:**
    - por quadro, cobrem em média 1.195 das 2.304 células de 64 px (52% da tela), e só 249 mudam de fato (11%);
    - 3.366.112 células cobertas sem mudar, contra 885.853 que mudaram.
  - **A tela quase nunca para por completo:**
    - nenhum quadro veio sem retângulo, e só 2 segundos não tiveram captura;
    - nos trechos "parados", algo pequeno ainda muda (cursor, relógio);
    - nenhum par sem retângulo teve bytes diferentes.
  - **Bytes BGRA antes de comprimir, por segundo, pelos retângulos:**
    - menos de 1 MB/s em 222 s (24%);
    - mediana de 518 MB/s;
    - 1 GB/s ou mais em 331 s (36%);
    - máximo de 2042 MB/s.
    - Comparando por célula, isso cai umas 4,8 vezes: mediana perto de 108 MB/s.
  - **Conclusões para a #19 e a #21:**
    - **No parado e na digitação:** os pedaços sem perdas são pequenos.
    - **Na rolagem e com vídeo:** só o automático (#21) dá conta. Um quadro de vídeo comprime pouco com LZ4, e 108 MB/s de imagem que não comprime passam dos ~820 Mbit/s do Wi-Fi calmo.
    - **No "Sem perdas" puro da 0.9.0:** a rolagem e o vídeo vão ficar lentos, como previsto.

### 2026-11-30 · Rodada 1 da 0.7.0, com o painel de estatísticas (#11)

- **Versões:** os apps 0.7.0 da branch do #11, MacBook com macOS 27.2.1 (26B131), iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0.
- **Condições:** uma sessão de 45 s pelo Wi-Fi do MacBook (`en0`), terminada no MacBook.
- **Números** (`scripts/probe session-report`):
  - **Quadros:** 1177 capturados, 7 descartados antes do codificador pela rede, 1169 decodificados.
  - **Na tela:** 95% dos que chegaram ao iMac.
  - **Captura até a tela:** p50 59 ms, p95 73 ms, máx 216 ms.
  - **Chegada ao iMac:** p95 24 ms.
  - **Segundos:** 3 travadas em 44, com o mais longo de 1 s e 4 descartes, logo no começo.
- **Conclusão:** o painel ligado não mudou os números da rodada 4 do #9 (p50 62–66 ms, p95 68–71 ms).

### 2026-11-30 · TLS com chave pré-compartilhada no Network.framework (#10)

- **Como foi medido:** com um programa de prova fora do projeto (no scratchpad), usando uma chave aleatória feita só para o teste.
- **Versões:** MacBook com macOS 27.2.1 (26B131), iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0.
- **No loopback do MacBook:**

  | Configuração | Resultado |
  |---|---|
  | TLS 1.3 com PSK | falha no handshake (-9858), com a chave certa ou errada |
  | TLS 1.2 `PSK_WITH_AES_128_GCM_SHA256` (0x00A8) | conecta; chave errada: "bad MAC" (-9820) |
  | TLS 1.2 `ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` (0xCCAC) | conecta |
  | TLS 1.2 `ECDHE_PSK_WITH_AES_128_CBC_SHA` e `_AES_256_CBC_SHA` | conectam (CBC: não usados) |

- **Entre os dois Macs:** o iMac escutou com a suíte 0xCCAC, e o handshake com o MacBook funcionou.
  - **Volume:** o MacBook, pelo Wi-Fi, mandou dados cifrados por 30 s, o limite do programa de prova. O iMac recebeu cerca de 208 MB, pelo menos uns 55 Mbit/s, o dobro dos 25 Mbit/s do vídeo.
  - **Vazão:** a vazão máxima com TLS não foi medida. Fica para antes do modo sem perdas da Fase 2, que pede muito mais banda.
- **Nos testes do app:** a sessão negocia TLS 1.2 (0x0303) com a suíte 0xCCAC, e os quadros decodificam como antes.

### 2026-11-30 · Rodada 4: os três modos do iMac, já com o registro por segundo (#9)

- **Versões:** os apps 0.5.0 da branch do #9, com o registro por segundo, a correção do reset e a recusa do empacotar.
- **Condições:**
  - três sessões curtas, cada uma num modo do iMac;
  - o MacBook pelo Wi-Fi e o iMac pelo cabo do roteador;
  - cada sessão terminou por ⌘Q: a primeira no MacBook, as outras duas no receptor.
- **Números** (`scripts/probe session-report`):

  | Modo do iMac | Duração | Na tela | Descartes | Chegada ao iMac, p95 | Até a tela: p50 / p95 / máx | p95 do segundo, mais frequente |
  |---|---|---|---|---|---|---|
  | "parece 2304 × 1296" | 52 s | 97% | 1 | 24 ms | 62 / 68 / 284 ms | 50–75 ms (81% dos segundos) |
  | **"parece 2048 × 1152" (1:1)** | 50 s | 98% | 4 | 23 ms | 64 / 71 / 225 ms | 50–75 ms (96%) |
  | "parece 2560 × 1440" | 20 s | 94% | 6 | 24 ms | 66 / 70 / 363 ms | 50–75 ms (85%) |

- **Leitura:**
  - **Wi-Fi do MacBook calmo:** o p95 até a chegada foi de 23–24 ms, contra 67 ms na sessão anterior. Com isso, de 94 a 98% dos quadros foram à tela.
  - **Travadas:** quase só no primeiro segundo, o do keyframe inicial, que é grande e enche a fila.
  - **O modo do iMac não muda o atraso:** o 1:1 só afeta a nitidez.
  - **O que sobra no atraso:** da captura ao quadro decodificado vão uns 20 ms; do decodificado à tela, uns 42 ms (2 a 3 vsyncs). Esse trecho final é o alvo do ajuste fino da Fase 2: o display link, a fila da `CAMetalLayer` e a composição do macOS.
- **Encerramentos:**
  - o ⌘Q no MacBook salvou o resumo ("o TelaExtra foi encerrado");
  - o ⌘Q no receptor apareceu no MacBook como "o outro lado fechou a conexão", sem erro de rede.

### 2026-11-30 · Segunda sessão real: o iMac no cabo (#9)

- **Versões:** as mesmas da primeira sessão.
  - **Receptor:** já com a correção do reset.
  - **Emissor:** o anterior ao registro por segundo. Ele ficou aberto durante o `scripts/empacotar`, e o processo antigo continuou rodando. Daí a recusa do empacotar com os apps abertos.
- **Condições:**
  - 212 s (3,5 minutos) de uso com janelas e vídeos, encerrados com **Desconectar**.
  - **Caminho:** o MacBook pelo Wi-Fi 5 GHz; o iMac pelo cabo de 1 Gbit/s até o roteador.
  - O iMac ainda em "parece 2304 × 1296" (o receptor registrou "1:1 false").
- **Quadros:**
  - **Capturados e enviados:** 7.525 capturados e 7.460 enviados.
  - **Descartados antes do codificador:** 64 (0,9%), pela rede.
  - **Decodificados:** 7.435, sem erro.
  - **Na tela:** 5.062 (68%).
- **Bitrate:** 14,6 Mbps; maior fila sem confirmação, 952 KiB.
- **Tempos:**

  | Da captura até… | ms |
  |---|---|
  | a saída do codificador | mín −0,5 · p50 12,2 · p95 19,6 · p99 24 · máx 136 |
  | a chegada no iMac | mín 0,9 · p50 15,6 · p95 67 · p99 97 · máx 158 |
  | o quadro decodificado | mín 5,1 · p50 21 · p95 78 · p99 103 · máx 403 |
  | **o quadro na tela** | **mín 41 · p50 61 · p95 74 · p99 100 · máx 228** |

- **Comparação com a primeira sessão,** com o Wi-Fi nos dois Macs:

  | | Wi-Fi nos dois | iMac no cabo |
  |---|---|---|
  | Descartados antes do codificador | 18% | 0,9% |
  | Captura → chegada, p95 | 230 ms | 67 ms |
  | Captura → tela, p50 / p95 / máx | 65 / 244 / 1002 ms | 61 / 74 / 228 ms |
  | Decodificados que foram à tela | 68% | 68% |

- **Leitura:**
  - **O Wi-Fi do iMac era a maior fonte dos picos e dos descartes.** Sem ele, o p95 caiu para um terço, e os descartes quase sumiram. O dono notou travadas bem menores, e até vídeos rodando bem.
  - **O que sobra do Wi-Fi:** o trecho do MacBook ainda dá um p95 de 67 ms até a chegada.
  - **Quadros que não chegam à tela:** continuam em 32%. Nesta sessão, o Wi-Fi do MacBook ainda variava (p95 de 67 ms até a chegada). Na rodada 4, com ele calmo (p95 de 23 ms), foram à tela de 94 a 98%. Os quadros pulados vêm quase todos da variação do Wi-Fi, e não dos dois relógios de 60 Hz.

### 2026-11-30 · Primeira sessão real do app (#9)

- **Versões:** MacBook com macOS 27.2.1 (26B131); iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0; apps 0.5.0 da branch do #9, antes do registro por segundo.
- **Condições:**
  - 10 minutos (603 s) de uso com janelas de verdade, encerrados com **Desconectar**.
  - **Caminho: Wi-Fi 5 GHz nos dois Macs.** O cabo do iMac foi ligado ao roteador às 02:35, no meio da sessão (log do kernel do iMac). Uma conexão TCP aberta continua na interface em que nasceu, então a sessão inteira passou pelo Wi-Fi do iMac.
  - O iMac em **"parece 2304 × 1296"**, e não no 1:1: a imagem foi redimensionada.
  - O estado do `awdl0` e do Controle Universal não ficou no resumo do app.
- **Quadros:**
  - **Capturados:** 21.586, uns 36 por segundo na média. Com a tela parada, o ScreenCaptureKit não entrega quadro.
  - **Enviados:** 17.670.
  - **Descartados antes do codificador:** 3.915, **todos pela rede** (18% dos capturados). Nenhum pelo codificador ocupado.
  - **Decodificados:** 17.616, por hardware e sem erro, com 1 keyframe e nenhum pedido de keyframe.
  - **Na tela:** 11.948 dos 17.606 relatados (68%).
- **Bitrate:** 12,2 Mbps na média; maior fila sem confirmação, 788 KiB.
- **Tempos:**

  | Da captura até… | ms |
  |---|---|
  | a saída do codificador | mín −1,3 · p50 13,5 · p95 20,6 · p99 21,7 · máx 197 |
  | a chegada no iMac | mín 2,4 · p50 22 · p95 230 · p99 403 · máx 960 |
  | o quadro decodificado | mín 6,7 · p50 28 · p95 237 · p99 411 · máx 965 |
  | **o quadro na tela** | **mín 41 · p50 65 · p95 244 · p99 424 · máx 1002** |

  - **Da chegada à saída do decodificador** (relógio do iMac): p50 4,8 · p95 22 · máx 241 ms.
  - **Relógio:** erro de até 1,4 ms.
- **Leitura:**
  - **Codificação:** a tela real codifica mais rápido que os quadros sintéticos (p50 13,5 contra 18–25 ms), porque a área que muda costuma ser pequena.
  - **Mínimo negativo:** o horário de captura do ScreenCaptureKit é o do vsync do monitor virtual, que às vezes cai pouco depois de o quadro já estar pronto.
  - **Da decodificação à tela:** vão uns 37 ms no p50 (65 − 28), entre a espera do vsync, a fila da `CAMetalLayer` e a composição do macOS. É o primeiro alvo do ajuste fino da Fase 2.
  - **Rede:** os picos do Wi-Fi mandam nos p95 (230 ms até a chegada) e nos 18% descartados. A segunda sessão, com o iMac no cabo, mostra que a maior parte vinha do Wi-Fi do iMac.
  - **No uso:** o dono notou só as travadas já esperadas.
- **Por segundo:** este resumo é de antes do registro e não tem os segundos. As próximas sessões têm, e o `scripts/probe session-report` mostra a análise.

### 2026-11-30 · Sessões sintéticas com o registro por segundo (#9)

- **Condições:**
  - `session-listen` no iMac e `session-send --seconds 30` no MacBook: quadros sintéticos 4096×2304 em 420v, HEVC a 25 Mbps.
  - O iMac desenha fora da tela.
  - **Caminho:** o MacBook pelo Wi-Fi 5 GHz; o iMac recebeu pelo cabo ligado ao roteador ("cabo (en0)" no `session-listen`).
  - O `awdl0` estava ativo e o processo `UniversalControl` rodava nos dois Macs.
- **Primeira rodada,** com o receptor relatando a cada 1 s: 6 dos 31 segundos ficaram sem relatório. Daí a decisão dos 0,5 s.
- **Segunda rodada,** com o receptor relatando a cada 0,5 s:
  - **Quadros:** 1.800 capturados, 1.797 enviados e decodificados; 3 descartados, todos no primeiro segundo, depois do keyframe.
  - **Na tela:** 75% dos que chegaram ao iMac.
  - **Captura → tela:** mín 31 · p50 49 · p95 86 · p99 121 · máx 345 ms.
  - **Por segundo (`session-report`):**
    - **p50 do segundo:** o mais frequente é 50–75 ms (52% dos segundos), com mediana de 50 ms.
    - **p95 do segundo:** o mais frequente é 50–75 ms (58%), com mediana de 73 ms.
    - **Travadas:** só 1 segundo travou, o do keyframe inicial.
  - **Captura → chegada ao iMac:** o p50 é de 23 ms, mas o p95 de cada segundo ficou em 75–100 ms em 84% dos segundos (96% na primeira rodada). Ou seja, quase todo segundo tem um pico de uns 80 ms no Wi-Fi do MacBook, como o ritmo de cerca de 2 picos por segundo medido no #2.
- **Comparação com 29/11:** o p95 até a chegada caiu de 224 ms para 85 ms. No #2, o iMac estava no Wi-Fi (`en1`); hoje ele recebe pelo cabo, e só o MacBook passa pelo Wi-Fi. Parte da diferença pode vir daí; a interface do iMac na sessão sintética de 29/11 não ficou registrada.
- **Fim da sessão:** numa terceira rodada de 10 s, já com a correção do reset, o iMac registrou o fim sem erro. Antes da correção, a segunda rodada tinha terminado com "Connection reset by peer".

### 2026-11-29 · Caminho de vídeo da Fase 1 (#9)

- **Versões:** MacBook com macOS 27.2.1 (26B131); iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0; sonda da branch do #9.
- **Entrada do codificador, BGRA contra 420v:**
  - **Comando:** `scripts/probe encode --size 4096x2304 --mbps 25 --seconds 10 --input <bgra|420v>`. Duas rodadas de cada, alternadas, com os mesmos quadros sintéticos.
  - **Resultado:** os dois sustentam 60 fps, com o mesmo bitrate.

    | Entrada | Codificação p50 (ms) | p95 | p99 |
    |---|---|---|---|
    | BGRA | 29,6–31,4 | 34,6–36,0 | 49–55 |
    | **420v** | **24,9–25,2** | **28,0–29,0** | **39–41** |

  - Hoje o `ave.hevc` ficou mais lento que no #3 (17 ms), nas duas entradas. As marcas de cor BT.709 não são a causa: sem elas, o BGRA deu 29 ms. Na sessão abaixo, a mesma codificação deu p50 17,6 ms.
- **Metal do receptor, fora da tela** (`render`): quadros sintéticos 4096×2304 convertidos para NV12 (BT.709), desenhados pelo shader e lidos de volta.

  | Mac | GPU | Desenho p50 / p95 (ms) | PSNR contra a origem |
  |---|---|---|---|
  | MacBook | Apple M2 | 3,1 / 5,6 | 39,1–39,2 dB |
  | iMac | AMD Radeon Polaris (OCLP) | 14,4 / 17,4 | 37,8–37,9 dB |

  - **O que fica no PSNR:** a perda que sobra é só a do 4:2:0. Uma matriz errada daria bem menos de 30 dB.
  - **No iMac, com quadros decodificados por hardware** (`render --file`, o stream HEVC 4096×2304 do #3): 600 de 600 quadros desenhados, p50 7,8–8,1 ms. A saída do decodificador vai direto para a textura do Metal.
  - **O que entra no tempo:** a leitura de volta pela PCIe, que a tela não faz.
- **A sessão entre os dois Macs, pelo Wi-Fi** (`session-listen` no iMac, `session-send` no MacBook):
  - **Condições:** quadros sintéticos 4096×2304 em 420v, HEVC 25 Mbps, 20 s; o iMac desenha fora da tela a 60 Hz, como o app a cada vsync. Wi-Fi 5 GHz; `awdl0` ativo nos dois Macs; o processo `UniversalControl` rodando nos dois.
  - **Quadros:** 1200 capturados, 1171 enviados e decodificados por hardware, 0 erros, 1 keyframe, nenhum pedido de keyframe.
    - **Descartes antes do codificador:** 29, sendo 25 por rede (10 deles logo depois do keyframe) e 4 pelo codificador ocupado.
    - **Maior fila sem confirmação:** 700 KiB.
  - **Tempos:**

    | Da captura até… | ms |
    |---|---|
    | a saída do codificador | p50 17,6 · p95 26 · p99 28 · máx 98 |
    | a chegada no iMac | mín 18 · p50 27 · p95 224 · p99 384 · máx 440 |
    | o quadro decodificado | mín 23 · p50 73 · p95 268 · p99 421 · máx 487 |
    | **o quadro desenhado** | **mín 31 · p50 63 · p95 267 · p99 416 · máx 493** |

  - **Relógio:** erro de até 1,4 ms.
  - **Bitrate:** 3,6 Mbps enquanto enviava; o texto sintético é fácil.
  - **Quadros na tela:** só 713 dos 1171 decodificados foram desenhados (61%).
    - Pelo Wi-Fi, os quadros chegam em rajadas, depois de cada pico. O receptor desenha o mais novo a cada vsync e pula os outros, o que dá uns 36 quadros/s efetivos.
    - Na mesma rajada, da chegada até sair do decodificador vai um p50 de 21 ms (p95 152), contra os 4 ms de cada decodificação: os quadros esperam na fila uns dos outros.
  - **Leitura:**
    - O piso do caminho inteiro é de uns 31 ms.
    - Os picos do `awdl0` (#2) continuam mandando nos p95.
    - A política de descarte faz o que deve: depois de um pico, vão os quadros novos, não os velhos.
    - Suavizar as rajadas (com um buffer, ao custo de atraso) ou tirar o Wi-Fi do caminho fica para o #6 e a Fase 2.
- **Com a tela real:** veja "2026-11-30 · Primeira sessão real do app".

### 2026-11-29 · Codificação no M2 e decodificação no iMac (#3)

- **Versões:** MacBook com macOS 27.2.1 (26B131); iMac com macOS 26.7.2 (25G332) e OCLP 3.0.0; sonda da branch do #3.
- **Quadros:** sintéticos, com texto de código fictício colorido sobre fundo escuro.
  - Metade do tempo rolando a 8 px por quadro, metade parados.
  - Entrada BGRA no codificador.
- **Comandos:**
  - `scripts/probe encode`: matriz inteira, 10 s por configuração, quadros a 60 Hz sem esperar a saída do anterior;
  - `scp` dos streams para o iMac e `scripts/imac decode --dir TelaExtra/streams`: 60 fps, saída NV12, hardware obrigatório.
- **Codificação no MacBook:** p50, p99 e fps sustentados; os bitrates são iguais a 25 e a 50 Mbps.

  | Configuração | Codificador | Nível (SPS) | Codificação p50 / p99 (ms) | fps |
  |---|---|---|---|---|
  | HEVC 4096×2304 | `ave.hevc` (hardware) | 6.0 | 17 / 34–51 | 60 |
  | HEVC 3840×2160 | `ave.hevc` | 5.1 | 15,5 / 23 | 60 |
  | HEVC 2 faixas de 2048×2304 | `ave.hevc` | 5.1 | 16 / 19–35 | 60 |
  | HEVC baixa latência 4096×2304 | `hevc.rtvc` | 6.0 | 112–114 / 121 | 42 |
  | HEVC baixa latência 3840×2160 | `hevc.rtvc` | 5.1–5.2 | 98 / 103 | 49 |
  | HEVC baixa latência, 2 faixas | `hevc.rtvc` | 5.1 | 108 / 110 | 44 |
  | H.264 baixa latência 4096×2304 | `h264.rtvc` | — | **não codifica** (nenhuma saída) | — |
  | H.264 baixa latência 3840×2160 | `h264.rtvc` | 5.2 | 91 / 95–126 | 53 |
  | H.264 baixa latência, 2 faixas | `h264.rtvc` | 5.2 | 98 / 100–162 | 41–48 |

  - **Latência dos `rtvc`:** os de baixa latência não sustentam 60 fps no M2 com entrada BGRA. Sozinho, um quadro leva 24–27 ms; com 60 por segundo, a fila cresce até cerca de 100 ms.
  - **Latência do `ave.hevc`:** fica em 16–17 ms e sustenta 60 fps com até 5 quadros dentro dele.
  - **Bitrate real:** 5–8 Mbps no total, rolando 8–11 Mbps e parado 1,6–5 Mbps, bem abaixo do pedido. O texto sintético é fácil, e a tela real vai ser medida na Fase 1.
  - **Propriedades recusadas:** o `ave.hevc` recusa `MaxFrameDelayCount = 0` (−12900), mas não reordena nem atrasa quadros. Os `rtvc` recusam `PrioritizeEncodingSpeedOverQuality`.
  - **Todos os streams:** um keyframe só (o primeiro), sem reordenação (DTS ausente ou igual ao PTS).
- **Decodificação no iMac**, todas por hardware e sem nenhum erro:

  | Stream | Nível | Decodificação p50 / p95 / p99 / máx (ms) | Prazos de 60 fps perdidos |
  |---|---|---|---|
  | HEVC 4096×2304 (`ave`) | **6.0** | 3,95 / 4,5 / 5,3–5,4 / 13–15 | 1 de 600 (o primeiro keyframe) |
  | HEVC 3840×2160 (`ave`) | 5.1 | 3,5 / 4,0 / 4,6–5,0 / 13 | 1 de 600 |
  | HEVC 2 faixas (`ave`), as duas em sequência | 5.1 | 4,55 / 5,1 / 5,8 / 19–20 | 2 de 600 |
  | HEVC 4096×2304 (`rtvc`) | 6.0 | 3,9 / 4,3 / 5,6 / — | 1 de 600 |
  | H.264 3840×2160 (`rtvc`) | 5.2 | 4,0–4,2 / 8,5–8,7 / 9,6 / 11 | 1–23 de 600 (23 no primeiro stream, com o decodificador ainda frio) |
  | H.264 2 faixas (`rtvc`) | 5.2 | 5,4 / 12,2 / 13,4–14,1 / 15 | 1–3 de 600 |

  - **O risco 1 não se confirmou:** o decodificador de hardware do iMac (macOS 26.7.2 com OCLP 3.0.0) aceita HEVC nível 6.0 em 4096×2304, com folga: 4 ms por quadro, contra 16,7 ms de prazo.
  - A decodificação por hardware também funciona numa sessão por SSH.
- **Ao vivo pelo Wi-Fi**, MacBook → iMac:
  - **Condições:** HEVC `ave` 4096×2304 a 25 Mbps por 20 s; Wi-Fi 5 GHz canal 52; Controle Universal desligado desde o #2; `awdl0` ativo.

  | | ms |
  |---|---|
  | Codificação (captura → saída do codificador) | p50 17 · p95 26 · p99 72 · máx 148 |
  | Captura → chegada inteira no iMac | mín 18,7 · p50 27 · p95 231 · p99 385 · máx 434 |
  | Decodificação no iMac | p50 4,0 · p95 4,5 · p99 5,5 · máx 16 |
  | **Captura → quadro decodificado no iMac** | **mín 22,6 · p50 47 · p95 297 · p99 417 · máx 545** |

  - **Resultado:** 1200 de 1200 quadros decodificados, um keyframe e 0 erros. 692 quadros (58%) passaram de 33 ms.
  - **Sincronia dos relógios:** erro de até 1,2 ms.
  - **Leitura:** o piso de cerca de 23 ms vem da codificação (17), da rede (~2) e da decodificação (4), e é o que se espera do cabo. O resto são os picos do `awdl0` medidos no #2, porque cada pico atrasa todos os quadros que estavam na fila.
- **Configuração escolhida para a Fase 1:**
  - **Codec:** HEVC Main 8 bits.
  - **Codificador:** o comum (`ave.hevc`), por hardware, em tempo real, sem reordenação e com keyframe só no começo ou sob pedido. O de baixa latência (`rtvc`) fica de fora: no M2 ele não sustenta 60 fps em 4K.
  - **Uma faixa só de 4096×2304, nível 6.0:** o iMac decodifica por hardware. As duas faixas ficam como reserva; funcionam e custam 0,6 ms a mais na decodificação.
  - **Bitrate inicial:** 25 Mbps, com teto de 50. Os dois cabem na vazão medida no #2 (104–162 Mbps).
  - **Entrega:** quadros a 60 Hz sem esperar o anterior, e descarte antes do codificador quando houver quadros demais dentro dele.
  - **Receptor:** decodifica em NV12 (a conversão para a tela fica no shader Metal) e pede keyframe quando perde a referência.
  - **Em aberto para a Fase 1:**
    - a entrada 420v direto do ScreenCaptureKit, em vez de BGRA: pode baratear a codificação e mudar o resultado do `rtvc`;
    - o bitrate real com a tela de verdade.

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

- **Quadros pulados pelo Wi-Fi (#9):**
  - **O que acontece:** depois de cada pico, os quadros chegam em rajada. O receptor mostra só o mais novo de cada vsync, então uma parte dos quadros decodificados nunca aparece: 39% na medição sintética de 29/11 e 32% nas duas sessões reais. Na primeira, outros 18% dos quadros capturados foram descartados antes do codificador, pela rede.
  - **Com o iMac no cabo:** os descartes caem para 0,9%. Os 32% caem para 2–6% quando o Wi-Fi do MacBook também está calmo (rodada 4). Com o MacBook também no cabo, a variação que sobra deve sumir.
  - **Como fica a imagem:** sempre a mais recente, mas o movimento pode parecer aos saltos.
  - **O que pode resolver:** a medição sem `awdl0` e por cabo (#6) e o ajuste fino da Fase 2.
- **Pedido do Keychain depois de cada build nova (#10):**
  - **Quando:** na primeira vez que a build nova lê a chave do pareamento, o macOS pede a senha das chaves, uma vez por Mac. Clicando "Permitir Sempre", não pergunta mais até a build seguinte.
  - **Por quê:** os apps são assinados com o "TelaExtra Dev", sem equipe da Apple, e o acesso ao item fica preso à build que o gravou.
  - **No uso diário:** sem builds novas, não pergunta.
- **O pareamento não protege o iMac de outro aparelho durante a janela (#10):** quem estiver na rede enquanto a janela está aberta pode parear com o iMac e mostrar imagens nele, mas não pode ver a tela do MacBook. A janela é curta (2 minutos), aceita um pareamento só, e o iMac mostra com qual MacBook ficou pareado.
- **O monitor virtual demora a sumir com a tela do MacBook dormindo (2026-11-30, #18):**
  - **O que aconteceu:** a sonda `display --check --variant c` encerrou o monitor, mas ele continuou em Ajustes → Monitores por menos de 1 minuto, sem nenhum processo do 2Displays rodando. Depois sumiu sozinho. A sonda espera só 5 s e acusou a falha.
  - **Diferença das outras vezes:** a tela do MacBook estava dormindo ("Display Asleep" no `system_profiler`).
  - **Para o app:** no **Desconectar** com a tela acesa, o monitor some na hora, como medido no #1.
- **Outros modos do monitor virtual nos Ajustes (#20):**
  - **O que é:** além dos dois do app, o macOS lista modos que ele mesmo acrescenta (800 × 600, 1024 × 768, 1920 × 1080 e outros).
  - **O que acontece:** a captura continua 4096 × 2304. Um modo que não é 16:9 aparece com faixas pretas dos lados, e os de 1× ficam com o texto miúdo ou borrado.
  - **Uso:** só "parece 2560 × 1440" e "parece 2048 × 1152". A escolha no menu de barra fica para a Fase 3.
- **O painel do iMac fica um pouco mais baixo em "parece 2560 × 1440" (#20):** ele conta a barra de menus do MacBook como no 2048 × 1152. A barra sai 20% menor no vídeo, e o painel fica uns 8 pontos mais abaixo do que precisava. Nada fica coberto.
- **Permissões do macOS no primeiro uso:**
  - **No MacBook:** a Gravação de Tela, e o app precisa ser aberto de novo depois de recebê-la.
  - **Nos dois Macs:** a Rede Local.
  - A identidade estável do "TelaExtra Dev" faz o macOS lembrar as permissões entre os builds.

- **Swift Testing só com as Command Line Tools:** o Swift Build não acha o plugin de macros, que fica em `usr/lib/swift/host/plugins/testing`. Contorno: `-Xswiftc -plugin-path -Xswiftc <CLT>/usr/lib/swift/host/plugins/testing`, que o `scripts/verificar` já passa. O sistema de build antigo (`--build-system native`) nem acha o módulo `Testing`.
- **Permissões do agente:** o Auto Mode recusa que o agente grave o `.claude/settings.json`. Quem instala e muda esse arquivo é o dono.
- **Testes que abrem processos:** a suíte precisa de `.serialized`, e o `ProcessRunner` fecha no pai a ponta de escrita dos pipes.
  - **O que aconteceu:** com testes em paralelo, um filho herdava a ponta de escrita do pipe de outro teste, a leitura nunca recebia o fim de arquivo e o `swift test` travou (2026-11-28).
  - **Proteção:** a espera tem prazo e gera erro, em vez de travar.
- **O iCloud tirou do disco arquivos do `.git` (2026-11-29):**
  - **Causa:** com o disco 94% cheio, o "Otimizar armazenamento" deixou só na nuvem cerca de 180 objetos do `.git`.
  - **Efeito:** o git lê os objetos com `mmap`, que falha em arquivo que só está na nuvem ("mmap failed: Operation canceled"). O `gh pr merge 7` entrou no GitHub, mas a atualização da `main` local parou no meio e deixou o `AGENTS.md` com 0 bytes.
  - **Correção:** o dono liberou espaço (56 GB livres) e marcou a pasta como **Manter Baixado**. A `main` foi atualizada, e o `git fsck --full` passou limpo.
  - **Para conferir:** `find .git -type f -flags +dataless` precisa voltar vazio. Para baixar um arquivo que está só na nuvem, basta lê-lo (`read()`); o `brctl download` não teve efeito.
- **Sem Rosetta no MacBook:** binários x86_64 (o receptor) não rodam aqui. Os testes conferem o pacote, a assinatura e o `Info.plist` do receptor, e o autoteste dele roda no iMac.
- **`Process.waitUntilExit()` em teste `async`:** trava.
  - **Causa:** ele espera um aviso no run loop da thread que lançou o processo, e depois de um `await` o código está em outra thread.
  - **O que aconteceu:** travou o `verificar --e2e` em 2026-11-29.
  - **Correção:** o `ProcessExit.wait` (em `testes/apoio/`) espera pelo `isRunning`.
- **Testes ponta a ponta de rede:** rodam um de cada vez (`swift test --no-parallel`, no `verificar --e2e`). Em paralelo, a vazão saturada de um teste atrapalharia os tempos medidos pelos outros.
- **Testes de tempo com o MacBook sobrecarregado (2026-11-30, #11):**
  - **O que aconteceu:** com carga média de 84 e só 177 MB de memória livre (Finder, `kernel_task` e iCloud ocupados, swap pesado), o `verificar --e2e` falhou em 19 conferências de tempo: picos de ping no loopback, um quadro descartado por codificador ocupado e p95 de 112 ms até a tela. Com a carga abaixo de 8, o mesmo código passou inteiro.
  - **O teste "Normal" da sonda de rede** (nenhum pico de ping acima de 20 ms no loopback em 1 s) falhou mais 2 vezes com a carga voltando ao normal (média de 5 minutos entre 12 e 25). Ele é o mais sensível.
  - **Nem toda falha era de carga:** um "Broken pipe" no fim da sessão, que apareceu junto, era um defeito, corrigido em Decisões.
  - **Antes de investigar uma falha de tempo:** confira a carga com `uptime`. Se estiver alta, espere baixar e rode de novo.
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
