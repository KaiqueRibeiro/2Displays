# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.5.0 · Alpha · O vídeo do monitor virtual no iMac (#9) · nos dois Macs · rodada 3

### Já conferido
- **Na rodada 2, por você:** conectar, a imagem no iMac, arrastar janelas, 10 minutos de uso e **Desconectar**. Só as travadas esperadas do Wi-Fi.
- **Pela automação:** o caminho inteiro com quadros sintéticos, o serviço do receptor do app e o registro de cada segundo da sessão.

### O que mudou desde a rodada 2
- **Números:** você não precisa mais anotar nada. O resumo da sessão guarda os números de cada segundo, e eu os analiso depois.
- **Texto do emissor ao conectar:** agora diz "Arraste janelas para o monitor “TelaExtra”; a posição dele fica em Ajustes do Sistema → Monitores." (sem "à direita").

### O que falta
- **Aviso do modo de tela:** na rodada 2, o iMac estava em "parece 2304 × 1296", e não em "parece 2048 × 1152". O receptor registrou que a imagem não saiu pixel a pixel, então o aviso amarelo devia ter aparecido.
- **Pixel a pixel:** ver a imagem em "parece 2048 × 1152", se você quiser.
- **⌘Q com a sessão no ar:** ainda não testado.

### Passos
1. **Instalar de novo.** No Terminal do MacBook:
   ```
   cd ~/Desktop/2Displays
   scripts/empacotar
   ```
   - O fim deve ser "✓ emissor instalado e conferido" e "✓ receptor instalado e conferido no iMac".
2. **O aviso amarelo, com o iMac como está ("parece 2304 × 1296").**
   1. Abra o **TelaExtra Receptor** no iMac e o **TelaExtra** no MacBook. Escolha o iMac e clique **Conectar**.
   2. Olhe o **topo da tela do iMac** logo ao conectar. Deve aparecer, por 15 segundos, uma faixa amarela que começa com "O iMac está em “parece 2304 × 1296”: a imagem sai redimensionada."
   3. Confira na janela do TelaExtra o texto novo: "Arraste janelas para o monitor “TelaExtra”…".
   4. Clique **Desconectar**.
3. **Pixel a pixel (se quiser).**
   1. No iMac, em **Ajustes do Sistema → Monitores**, escolha **"parece 2048 × 1152"**.
   2. No MacBook, clique **Conectar** de novo. O receptor confere o modo no começo de cada sessão, e agora não deve aparecer aviso.
   3. Compare a nitidez do texto com a da rodada 2.
   4. Se preferir manter o iMac em "parece 2304 × 1296" no dia a dia, me diga: dá para tratar isso numa versão futura.
4. **Usar uns minutos,** do jeito que preferir. Não precisa anotar nada.
5. **Encerrar conectado.** Com a sessão no ar, encerre o TelaExtra com **⌘Q**.
   - **No MacBook:** o monitor "TelaExtra" some, e as janelas voltam para a tela do MacBook.
   - **No iMac:** volta "Aguardando conexão do MacBook…", com "Conexão encerrada pelo MacBook.".
6. **Me diga:**
   - se a faixa amarela apareceu no passo 2;
   - se notou diferença de nitidez no passo 3 (e em qual modo pretende usar o iMac);
   - se o ⌘Q deu o esperado;
   - o texto exato de qualquer mensagem diferente.

   Eu leio os resumos das sessões em `~/Library/Caches/TelaExtra/sessoes/` e passo os números para o `NOTES.md`.
