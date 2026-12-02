# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.9.0 · Beta · Modo sem perdas (#19) e sempre pelo cabo (#25) · nos dois Macs · rodada 3

### O que mudou desde a rodada 2
- **As duas quedas no "Sem perdas" vinham do painel de estatísticas.**
  - No modo sem perdas, o tempo "Codificar" do segundo às vezes fica um pouco abaixo de zero (até −10 ms). É uma diferença de horário que o próprio macOS dá ao quadro.
  - O iMac recusava esse número e fechava a sessão.
  - **Agora** ele aceita, e o MacBook nunca manda um número que o iMac recusaria.
- **O resto da rodada 2 ficou certo:** a nitidez, nada de "fantasma" e todas as sessões pelo cabo.
- **Como as duas sessões caíram antes de a tela parar,** a conferência pixel a pixel ainda não rodou no uso real. É ela que falta.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
   - **Pedido do Keychain:** como é uma build nova, o macOS pede a senha das chaves uma vez em cada Mac, ao conectar. Clique **Permitir Sempre**.
2. **O iMac em "parece 2048 × 1152"**, como na rodada 2 (Ajustes do Sistema → Monitores).
3. **No MacBook, escolha Modo: Sem perdas e clique Conectar.** Use por uns 5 minutos: digite, role arquivos, arraste janelas, abra menus.
   - Se ligar o painel (tecla S no iMac), a linha **Codificar** pode mostrar um número negativo pequeno. É esperado.
4. **Algumas vezes no meio, deixe a tela parada por uns 2 segundos.** O MacBook confere sozinho a imagem do iMac, pixel a pixel, e anota no resumo.
5. **Clique Desconectar.**
6. **Me diga** se a sessão caiu alguma vez. Os números e o resultado da conferência eu tiro do resumo da sessão.
