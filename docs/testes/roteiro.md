# Roteiro de teste do dono

Só o que está em aberto e só o que a automação não confere: a tela do iMac, os Ajustes do Sistema, o uso no dia a dia. O resultado do `scripts/verificar` vai no PR.

## 0.2.0 · PoC · Rede pelo Wi-Fi (#2) · nos dois Macs

A automação já mediu tudo pelo SSH, com o Controle Universal ligado e depois desligado. Os números estão no `NOTES.md` e no PR. Não há nada para olhar na tela.

Mesmo com o Controle Universal desligado, os picos de atraso vêm cerca de duas vezes por segundo, e o `awdl0` continua ativo nos dois Macs. Falta saber quem o mantém ativo. Isso depende de ajustes que só você muda.

1. **Medição extra, opcional: sem AirDrop, Handoff e Receptor AirPlay.**
   - Nos dois Macs, em Ajustes do Sistema → Geral → AirDrop e Handoff:
     - AirDrop: **Ninguém**;
     - desligue "Permitir Handoff entre este Mac e seus dispositivos do iCloud";
     - desligue **Receptor AirPlay**.
   - Deixe o Controle Universal desligado.
   - Me avise. Eu repito o ping de 60 s pelo SSH e comparo com as medições anteriores.
   - Depois, volte os ajustes como preferir.
2. **Me diga:**
   - se quer a medição extra antes do merge;
   - ou se prefere seguir para o #3 (codificação e decodificação) com estes números.
