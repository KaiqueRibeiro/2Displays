# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.6.0 · Alpha · Pareamento e sessão cifrada (#10) · nos dois Macs · rodada 2

### Já conferido
- **Na rodada 1, por você:**
  - a recusa com a janela fechada;
  - o código errado;
  - o pareamento;
  - a sessão;
  - a reconexão sem parear.
- **Pela automação:** a máscara do campo (só dígitos, no máximo 6, espaço depois do terceiro) e o pareamento conferido nos testes.

### O que mudou desde a rodada 1
- **Formato:** o campo "Código do iMac" mostra o código como a tela do iMac, "000 000". Ele só aceita dígitos e põe o espaço sozinho.
- **Pareamento automático:** ele conclui no sexto dígito, sem botão. O botão Confirmar saiu.
- **Parear de novo:** com o pareamento aberto no iMac (P), o botão do MacBook vira **Parear**, mesmo que eles já estejam pareados. Antes não havia como parear de novo.

### Passos
1. **Fechar os apps e instalar.**
   1. Encerre o **2Displays** no MacBook e o **2Displays Receptor** no iMac, com ⌘Q.
   2. No Terminal do MacBook:
      ```
      cd ~/Desktop/2Displays
      scripts/empacotar
      ```
2. **Parear de novo**, para ver o campo novo (o pareamento novo substitui o atual).
   1. Abra os dois apps. No MacBook, o botão diz **Conectar**, porque eles já estão pareados.
   2. No iMac, aperte **P**. Em alguns segundos, o botão do MacBook passa a dizer **Parear**. Clique nele.
   3. Digite o código do iMac. O campo deve mostrar "123 456" enquanto você digita, e o pareamento deve concluir sozinho no sexto dígito.
   4. Opcional: aperte P de novo no iMac, clique Parear e digite um código errado. Ele também deve ser recusado sozinho no sexto dígito.
3. **Conectar** e conferir a imagem. Depois encerre.
4. **Me diga** se o campo e o pareamento automático ficaram como você queria.
