# Nexcore AR Analytics

**[Read in English »](README.md)**

Un proyecto de analítica de cuentas por cobrar (AR) de punta a punta — desde archivos CSV en bruto hasta un dashboard de Power BI validado — construido para demostrar cómo un analista convierte datos transaccionales en una historia lista para la toma de decisiones de la gerencia.

Empresa ficticia: **Nexcore Electrical Equipment S.A.**, fabricante industrial de equipos eléctricos. Desarrollado por **Max (Augusto Sander)** como proyecto de portfolio para posiciones de Analista Contable y analista de datos en Montevideo, Uruguay.

---

## Por qué existe este proyecto

La mayoría de los "dashboards" de AR se quedan en las tarjetas de KPI: saldo abierto, DSO, tasa de cobranza. Este proyecto va un paso más allá — cada número en cada página se puede rastrear hasta la lógica SQL que fue validada contra los datos de origen antes de construir una sola visualización, y el resultado final es un análisis escrito, no solo un reporte. El objetivo fue trabajar como lo haría un analista de AR real: extraer los datos, construir la lógica, validarla, y luego explicarle a la gerencia qué significa y qué hacer al respecto.

## La historia del negocio

A la fecha de reporte fija (30-06-2025), los indicadores generales de AR de Nexcore se ven saludables — un Índice de Efectividad de Cobranza (CEI) de 95.74%, una tasa de cobranza de 94.53%, y un DSO de 17.64 días frente a un plazo promedio de 44 días. Pero ese panorama general esconde un problema de concentración: solo 7 de los 20 clientes de Nexcore tienen saldo abierto, y apenas 4 de ellos — Blackwell & Reed Electric, Neves Industrial, Electrotek Distribuidora y Torres Construcciones — representan aproximadamente el 80% tanto del AR abierto como del vencido. Tres de esos cuatro ya están al 95%+ de su límite de crédito. Las disputas por precio y entrega generan más de la mitad del valor total en disputa, el proceso de cobranza muestra una falla clara (la tasa de resolución de dunning cae de 87.5% a 0% una vez que un caso escala a su tercer nivel), y el 100% de la exposición cambiaria de la empresa está concentrada en ese mismo grupo reducido de cuentas. La página de Executive Insight del dashboard desarrolla esto en detalle, con referencias a las páginas donde cada afirmación puede verificarse.

## Pipeline

```
CSV → SQLite → SQL → Power BI Desktop
```

- **CSV** — 6 archivos de origen (clientes, facturas, pagos, disputas, cobranzas/dunning, tipos de cambio), nunca modificados después de la importación.
- **SQLite** — una base de datos relacional construida a partir de los CSVs mediante un esquema y un script de carga documentados.
- **SQL** — 8 módulos analíticos que cubren antigüedad de saldos (aging), balance por cliente, DSO, efectividad de cobranza, disputas, comportamiento de pago, exposición cambiaria y riesgo crediticio. Estos archivos SQL son la única fuente de verdad para cada regla de negocio del proyecto.
- **Power BI Desktop** — las medidas DAX son traducciones directas de la lógica SQL aprobada, nunca al revés. Cada número del dashboard fue validado contra su benchmark en SQL antes de considerarse definitivo.

Sin Python, automatización ni APIs en ningún punto del pipeline de producción — Python se usó únicamente para verificación y pruebas, nunca para la lógica de negocio.

## Páginas del dashboard

### 1. Executive AR Overview (Resumen Ejecutivo de AR)
![Executive AR Overview](screenshots/executive_ar_overview.jpg)
La vista resumen: AR abierto y vencido, DSO, CEI, porcentajes de exposición a clientes de alto riesgo y a moneda extranjera, un desglose por antigüedad de saldos, los principales clientes por AR abierto, y el Executive Insight completo con hallazgos y recomendaciones referenciados por página.

### 2. AR Aging & Customer Exposure (Antigüedad de Saldos y Exposición por Cliente)
![AR Aging & Customer Exposure](screenshots/ar_aging_&_customer_exposure.jpg)
Una vista navegable del libro de antigüedad de saldos — filtrable por país, nivel de riesgo y gerente de cuenta — con una tabla a nivel de cliente que muestra saldo, monto vencido, monto en disputa y días de mora por cuenta.

### 3. Collections & Payment Performance (Cobranza y Desempeño de Pagos)
![Collections & Payment Performance](screenshots/collections_&_payment_performance.jpg)
Efectividad de cobranza, tasa de cobranza por gerente de cuenta, y una tabla de resolución de dunning por nivel de escalamiento — aquí es donde la falla del proceso de cobranza (0% de resolución en el nivel 3) se ve directamente reflejada en los datos.

### 4. Disputes & Credit Risk (Disputas y Riesgo Crediticio)
![Disputes & Credit Risk](screenshots/disputes_&_credit_risk.jpg)
Valor de disputas abiertas y totales por motivo, AR de alto riesgo por cliente, y una tabla de utilización de crédito que muestra exactamente qué cuentas están cerca de o en su límite de crédito.

### 5. Country & Currency Exposure (Exposición por País y Moneda)
![Country & Currency Exposure](screenshots/country_&_currency_exposure.jpg)
AR abierto y DSO desglosados por país y moneda, aislando con precisión cuánto del libro de cuentas por cobrar está expuesto a movimientos de BRL y UYU.

### 6. Validation / Reconciliation (Validación / Conciliación)
![Validation / Reconciliation](screenshots/validation_reconciliation.jpg)
Una comparación directa, lado a lado, de cada KPI principal contra su benchmark en SQL. Esta página existe para que la credibilidad del dashboard no sea una afirmación — sea verificable, en la misma página donde están los números.

## Métricas clave (validadas contra benchmarks de SQL)

| KPI | Valor |
|---|---:|
| AR Abierto USD | $121,976.30 |
| AR Corriente USD | $15,072.31 |
| AR Vencido USD | $106,903.99 |
| AR 90+ días USD | $14,534.88 |
| Total Facturado USD | $2,524,455.23 |
| DSO | 17.64 días |
| CEI | 95.74% |
| Tasa de Cobranza | 94.53% |
| AR en Disputa Abierta USD | $40,558.66 |
| Valor Total en Disputa USD | $50,029.26 |
| AR de Alto Riesgo USD / % | $82,018.53 / 67.24% |
| AR en Moneda Extranjera USD / % | $54,478.91 / 44.66% |

## Reproducibilidad

Esto no es solo una afirmación — fue puesto a prueba. La base de datos SQLite se reconstruyó desde cero usando únicamente el script de esquema, el script de carga y los 6 CSVs de origen, y luego se comparó contra la base de datos en vivo: cada tabla coincidió, los 8 módulos SQL reprodujeron exactamente cada benchmark mencionado arriba, y una muestra de las medidas DAX detrás del dashboard (DSO, CEI, entre otras) se confirmó que son fórmulas puras, sin ningún valor codificado manualmente. Al reemplazar los datos por cualquier dataset de AR con el mismo esquema y actualizar el único parámetro de fecha de reporte, todo el framework — SQL, DAX y dashboard — se reconstruye con los nuevos números.

## Herramientas necesarias para reconstruir este proyecto

- **SQLite3** (CLI o cualquier cliente compatible con SQLite) — crea la base de datos a partir de `sql/schema/create_tables.sql` y carga los 6 CSVs mediante `sql/load/load_data.sql`.
- **Driver ODBC de SQLite** — necesario para que Power BI Desktop se conecte al archivo `.db`.
- **Power BI Desktop** — abre `powerbi/nexcore_ar_analytics.pbix` y actualiza contra la base de datos reconstruida.
- **Git** — clona el repositorio.
- **Python 3.x** (opcional) — usado únicamente para verificación y pruebas durante el desarrollo, nunca para la lógica de producción; no es necesario para reproducir el dashboard en sí.

## Estructura del repositorio

```
nexcore-ar-analytics/
├── data/
│   ├── raw/                        # 6 CSVs de origen
│   └── database/
│       └── nexcore_ar_analytics.db # Base de datos SQLite
├── sql/
│   ├── schema/create_tables.sql
│   ├── load/load_data.sql
│   ├── queries/                    # 8 módulos analíticos — fuente de verdad
│   └── data_quality_checks/
├── docs/
│   └── data_dictionary.md
├── screenshots/                    # Imágenes de las páginas del dashboard usadas arriba
├── powerbi/
│   └── nexcore_ar_analytics.pbix
├── README.md                       # Versión en inglés
└── README.es.md                    # Este archivo
```
