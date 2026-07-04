---
description: Revisar o ledger de aprendizado e promover pegadinhas recorrentes para o AGENTS.md
---

Você vai transformar o ledger de aprendizado em conhecimento permanente.
Siga EXATAMENTE estes passos:

1. Leia `.opencode/os/memory/ledger.md`. Se não existir ou estiver vazio,
   informe "Nenhum aprendizado registrado ainda" e PARE.

2. As entradas têm dois tipos:
   - `[blocked]` — comando que o gateguard bloqueou (near-miss / regra violada)
   - `[failure]` — comando que falhou na execução

3. Agrupe as entradas por padrão/causa raiz. Conte as recorrências.
   Ignore ruído (erro único e trivial). Foque no que se repete.

4. Para cada padrão RECORRENTE (2+ ocorrências) ou grave, proponha uma
   entrada curta para a seção "## Pegadinhas conhecidas" do AGENTS.md:
   uma linha, no imperativo, dizendo o que fazer/evitar.

5. Mostre as propostas ao humano em formato de diff e PERGUNTE quais promover.
   NÃO edite o AGENTS.md sem confirmação.

6. Após confirmação, adicione as entradas aprovadas na seção
   "## Pegadinhas conhecidas" do AGENTS.md (crie a seção se não existir).

7. Ofereça arquivar o ledger processado (renomear para
   `.opencode/os/memory/ledger.<data>.md`) para começar limpo.
