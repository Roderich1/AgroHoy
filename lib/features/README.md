# Feature boundaries

Place business rules and persistence ports in each feature's `domain/`
layer, Drift implementations in `data/`, and Flutter/Riverpod components in
`presentation/`.

| Feature | Data and behavior it owns |
| --- | --- |
| `campanas` | Campaigns, growers, and plots with allocated area |
| `catalogo` | Canonical products and their aliases |
| `compras` | Purchase notes, returns, delivery and third-party lines |
| `inventario` | Stock layers, FIFO allocation, Kardex and counts |
| `aplicaciones` | Field applications, doses and recipe cloning |
| `conciliacion` | Physical and financial reconciliation and grower settlements |
