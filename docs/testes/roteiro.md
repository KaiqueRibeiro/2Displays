# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.10.0 · Beta · Mais espaço com nitidez (#20) · nos dois Macs · rodada 1

### O que é novo
- **O monitor "2Displays" do MacBook passa a ter o espaço de "parece 2560 × 1440"**, maior que os 2048 × 1152 de antes.
- **O MacBook reduz a imagem para o tamanho do iMac uma vez só**, como o próprio macOS faz num monitor em modo "parece".
- **O iMac fica em "parece 2048 × 1152".** Nesse modo cada pixel do vídeo é um pixel do painel, e o texto sai nítido.
- **Antes, com o iMac em "parece 2560 × 1440",** a imagem era ampliada e reduzida de novo no iMac, e borrava.

### Já conferido pela automação e pela sonda
- **No seu MacBook, pela sonda:** o monitor do app nasce em 2560 × 1440 (5120 × 2880 pixels), com o 2048 × 1152 também na lista, e some na hora ao encerrar.
- **No loopback:** o modo sem perdas com a imagem reduzida chega ao receptor exata, byte a byte.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - **Pedido do Keychain:** como é uma build nova, o macOS pede a senha das chaves uma vez em cada Mac, ao conectar. Clique **Permitir Sempre**.
2. **O iMac em "parece 2048 × 1152"** (Ajustes do Sistema → Monitores, o tamanho de texto padrão).
   - Fora das sessões, a tela do próprio iMac fica com o texto maior. É o modo em que o vídeo sai pixel a pixel. Se o iMac estiver em outro modo, o receptor mostra o aviso.
3. **No MacBook, Modo: Só vídeo, e clique Conectar.**
   - Em Ajustes do Sistema → Monitores do MacBook, o monitor **2Displays** deve estar em **2560 × 1440**.
   - **Esperado no iMac:** a imagem inteira, sem faixa preta nem pedaço cortado, com o espaço maior de 2560 × 1440.
4. **Compare a nitidez.** Abra no monitor estendido um editor com código colorido e o Terminal.
   - **Esperado:** texto mais nítido que antes, quando o iMac ficava em "parece 2560 × 1440".
   - No "Só vídeo", a cor ainda vaza um pouco em volta das letras coloridas. É o vídeo de sempre.
5. **Desconectar, Modo: Sem perdas, Conectar.** Use uns 2 minutos, deixando a tela parada uns 2 segundos algumas vezes.
   - **Esperado:** com a tela parada, as letras coloridas ficam com a borda limpa. Rolagens continuam lentas nesse modo, como na 0.9.0.
   - **Não deve aparecer:** cursor, menu ou pedaço de janela "fantasma", que fica para trás e não some.
6. **Opcional, o outro modo:** com a sessão ligada, em Ajustes → Monitores do MacBook, troque o 2Displays para **2048 × 1152**.
   - A imagem do iMac deve acompanhar, com o texto maior. Depois, **Desconectar** e **Conectar**: veja se o macOS lembrou o 2048 × 1152.
   - Volte para 2560 × 1440 no fim.
7. **Me diga:**
   - se o espaço ficou maior e o texto nítido;
   - se viu faixa preta, imagem cortada, borrão ou "fantasma";
   - no passo 6, se a imagem acompanhou a troca e se o macOS lembrou o modo.
   - Os números e a conferência pixel a pixel eu tiro dos resumos das sessões.
