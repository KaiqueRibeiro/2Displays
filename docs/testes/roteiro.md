# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.9.0 · Beta · Modo sem perdas (#19) e sempre pelo cabo (#25) · nos dois Macs · rodada 2

### O que mudou desde a rodada 1
- **Na rodada 1, o app conectou pelo Wi-Fi mesmo com o cabo ligado.** Ele não via o cabo, porque procurava pelo caminho da internet, e o cabo direto não tem roteador.
- **Agora**, com o cabo ligado, a janela mostra "Procurando … pelo cabo (en7)…" e depois "Conectado a … pelo cabo (en7)".
- **Conferido por mim no seu cabo, com a sonda:**
  - a sessão foi pelo en7;
  - 928 Mbit/s;
  - ping de 0,8 ms;
  - a conferência pixel a pixel deu exata.

### O que é novo
- **"Modo: Só vídeo / Sem perdas"** na janela do 2Displays no MacBook.
- **No "Sem perdas":** com a tela parada, o iMac mostra exatamente os pixels do MacBook, sem o borrão de cor do texto colorido.
- **Rolagens e vídeos ficam lentos nesse modo** (perto de 15 quadros por segundo com a tela inteira mudando). É esperado: o modo automático da 0.11.0 junta os dois.
- **Com o cabo de rede direto entre os dois Macs, a sessão vai sempre por ele**, mesmo com o Wi-Fi ligado para a internet. Sem o cabo, vai pelo Wi-Fi como antes.

### Já conferido pela automação e pelas sondas
- **Loopback:** depois de rolar e parar, a imagem do receptor é a do MacBook byte a byte, inclusive quando a captura esquece de avisar o que mudou e quando a rede trava por 1 s.
- **Entre os seus dois Macs**, com quadros sintéticos e sem tocar nas telas: a GPU do iMac conferiu a imagem pixel a pixel, exata.

### Passos
0. **Ligar o cabo direto** (uma vez).
   1. Tire do roteador o cabo de rede do iMac e ligue o cabo no adaptador USB-C → Ethernet do MacBook.
   2. **No iMac:** em Ajustes do Sistema → Wi-Fi, confira que o Wi-Fi está ligado e conectado à rede da casa. A internet do iMac passa a vir por ele.
   3. **Nos dois Macs, nada para configurar.** Em Ajustes → Rede, a Ethernet aparece com bolinha amarela e "IP autoatribuído" depois de uns 30 s. É o normal sem roteador.
   4. **Seu atalho `imac` do SSH:** se ele usa um IP fixo (`192.168…`), troque o `HostName` pelo nome `.local` do iMac. Senão, eu perco o acesso ao iMac.
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - **Pedido do Keychain:** como é uma build nova, o macOS pede a senha das chaves uma vez em cada Mac, ao conectar. Clique **Permitir Sempre**.
2. **Só para este teste, o iMac em "parece 2048 × 1152".**
   - No iMac: Ajustes do Sistema → Monitores, escolha o tamanho de texto padrão ("parece 2048 × 1152").
   - Nesse modo cada pixel do MacBook é um pixel do painel, e dá para ver a nitidez de verdade. Em "parece 2560 × 1440", a imagem é redimensionada e borra um pouco.
   - **Depois do teste, pode voltar para 2560 × 1440.** A 0.10.0 dá esse espaço com a nitidez.
3. **Comparar a nitidez.**
   1. No MacBook, escolha **Modo: Só vídeo** e clique **Conectar**. A janela deve dizer **"Conectado a … pelo cabo (enX)"**, e o painel do iMac (tecla S), na linha **Rede**, "cabo". Abra no monitor estendido um editor com código colorido (ou o Terminal colorido).
   2. Clique **Desconectar**, escolha **Modo: Sem perdas** e clique **Conectar**. Olhe o mesmo texto.
   - **Esperado:** no "Sem perdas", as letras coloridas ficam com a borda limpa, como na tela do MacBook. No "Só vídeo", a cor vaza um pouco em volta das letras.
4. **No "Sem perdas", use um pouco:**
   - digite, abra menus, mova o mouse, arraste uma janela e role um arquivo comprido;
   - **esperado:** a rolagem e o arraste ficam lentos, mas a imagem final fica certa;
   - **não deve aparecer:** cursor, menu ou pedaço de janela "fantasma", que fica para trás e não some.
5. **Deixe a tela parada por uns 2 segundos** em algum momento. O MacBook confere sozinho a imagem do iMac, pixel a pixel, e anota no resumo.
6. **Clique Desconectar e Conectar de novo** (no "Sem perdas"): a imagem inteira deve aparecer.
7. **Opcional, a reserva do Wi-Fi:** clique **Desconectar**, tire o cabo do adaptador e clique **Conectar**. A janela deve dizer "pelo Wi-Fi". Ligue o cabo de novo e, depois de uns 30 s, **Desconectar** e **Conectar**: volta a dizer "pelo cabo".
8. **Me diga:**
   - se viu a diferença de nitidez entre os dois modos;
   - se apareceu algum "fantasma" que não sumiu;
   - como sentiu a lentidão da rolagem;
   - se a janela disse "pelo cabo" em todas as conexões com o cabo ligado.
