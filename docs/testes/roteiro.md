# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.5.0 · Alpha · O vídeo do monitor virtual no iMac (#9) · nos dois Macs · rodada 4

### Já conferido
- **Por você, nas rodadas 2 e 3:**
  - conectar e ver a imagem no iMac;
  - arrastar janelas;
  - usar com janelas e vídeos;
  - **Desconectar**;
  - a faixa amarela do modo de tela.
- **Com o iMac no cabo do roteador:** as travadas ficaram bem menores (95% dos quadros com até 74 ms, contra 244 ms com o Wi-Fi nos dois Macs).
- **Pela automação:**
  - o caminho inteiro com quadros sintéticos;
  - o serviço do receptor do app;
  - o fim da sessão sem "erro de rede", dos dois lados;
  - o registro de cada segundo.

### Por que mais uma rodada
Na rodada 3, o TelaExtra do MacBook ficou aberto durante o `scripts/empacotar`, e a sessão rodou com o emissor **anterior**. Não foram testados, com o código novo:
- o texto novo ao conectar;
- o registro de cada segundo;
- o ⌘Q com a sessão no ar.

Agora o `scripts/empacotar` recusa instalar com os apps abertos.

### Passos
1. **Fechar os dois apps e instalar.**
   1. Encerre o **TelaExtra** no MacBook (⌘Q) e o **TelaExtra Receptor** no iMac (⌘Q).
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - O fim deve ser "✓ emissor instalado e conferido" e "✓ receptor instalado e conferido no iMac".
   - Se aparecer "Recusado: está aberto…", feche o app citado e rode de novo.
2. **Conectar.**
   1. Abra o **TelaExtra Receptor** no iMac e o **TelaExtra** no MacBook. Escolha o iMac e clique **Conectar**.
   2. Confira o texto na janela do TelaExtra: "Arraste janelas para o monitor “TelaExtra”; a posição dele fica em Ajustes do Sistema → Monitores."
3. **Pixel a pixel (opcional).** O iMac está em "parece 2304 × 1296", e conferi que ele oferece "parece 2048 × 1152".
   1. Clique **Desconectar**.
   2. No iMac, abra **Ajustes do Sistema → Monitores**. Na fileira de ícones de resolução, que vai de "Texto maior" a "Mais espaço", passe o mouse sobre cada ícone: o macOS mostra o tamanho de cada um. Escolha o de **2048 × 1152**, que é o padrão do iMac e fica logo à esquerda do escolhido hoje.
      - Se em vez dos ícones houver uma lista, ou um botão **Avançado…** com a opção de mostrar as resoluções como lista, escolha **2048 × 1152**.
   3. Clique **Conectar** de novo. Não deve aparecer a faixa amarela.
   4. Compare a nitidez do texto com a de antes.
   - Se preferir o iMac em "parece 2304 × 1296" no dia a dia, tudo bem: para o TelaExtra, o melhor é o 2048 × 1152, e isso fica para uma decisão futura.
4. **Usar uns minutos,** com janelas e vídeos, sem anotar nada.
5. **Encerrar conectado.** Com a sessão no ar, encerre o TelaExtra com **⌘Q**.
   - **No MacBook:** o monitor "TelaExtra" some, e as janelas voltam para a tela do MacBook.
   - **No iMac:** volta "Aguardando conexão do MacBook…", com "Conexão encerrada pelo MacBook.".
6. **Me diga:**
   - se o texto do passo 2 apareceu;
   - se achou o modo do passo 3 e se notou diferença de nitidez;
   - se o ⌘Q deu o esperado;
   - o texto exato de qualquer mensagem diferente.

   Eu leio os resumos das sessões em `~/Library/Caches/TelaExtra/sessoes/` e passo os números para o `NOTES.md`.
