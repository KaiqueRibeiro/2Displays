# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.9.0 · Beta · Modo sem perdas (#19) · nos dois Macs · rodada 1

### O que é novo
- **"Modo: Só vídeo / Sem perdas"** na janela do 2Displays no MacBook.
- **No "Sem perdas":** com a tela parada, o iMac mostra exatamente os pixels do MacBook, sem o borrão de cor do texto colorido.
- **Rolagens e vídeos ficam lentos nesse modo** (perto de 15 quadros por segundo com a tela inteira mudando). É esperado: o modo automático da 0.11.0 junta os dois.

### Já conferido pela automação e pelas sondas
- **Loopback:** depois de rolar e parar, a imagem do receptor é a do MacBook byte a byte, inclusive quando a captura esquece de avisar o que mudou e quando a rede trava por 1 s.
- **Entre os seus dois Macs**, com quadros sintéticos e sem tocar nas telas: a GPU do iMac conferiu a imagem pixel a pixel, exata.

### Passos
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
   1. No MacBook, escolha **Modo: Só vídeo** e clique **Conectar**. Abra no monitor estendido um editor com código colorido (ou o Terminal colorido).
   2. Clique **Desconectar**, escolha **Modo: Sem perdas** e clique **Conectar**. Olhe o mesmo texto.
   - **Esperado:** no "Sem perdas", as letras coloridas ficam com a borda limpa, como na tela do MacBook. No "Só vídeo", a cor vaza um pouco em volta das letras.
4. **No "Sem perdas", use um pouco:**
   - digite, abra menus, mova o mouse, arraste uma janela e role um arquivo comprido;
   - **esperado:** a rolagem e o arraste ficam lentos, mas a imagem final fica certa;
   - **não deve aparecer:** cursor, menu ou pedaço de janela "fantasma", que fica para trás e não some.
5. **Deixe a tela parada por uns 2 segundos** em algum momento. O MacBook confere sozinho a imagem do iMac, pixel a pixel, e anota no resumo.
6. **Clique Desconectar e Conectar de novo** (no "Sem perdas"): a imagem inteira deve aparecer.
7. **Me diga:**
   - se viu a diferença de nitidez entre os dois modos;
   - se apareceu algum "fantasma" que não sumiu;
   - como sentiu a lentidão da rolagem;
   - em que conexão: Wi-Fi ou cabo.
