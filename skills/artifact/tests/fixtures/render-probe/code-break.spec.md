::: masthead {visual="none: probe fixture, nothing to draw"}
# Rutas largas en una tabla de archivos

Una ruta larga en prosa: `services/billing/invoice_generator_v2/build_monthly_summary_report.py` y un módulo `frontend.components.dashboard_widgets.revenue_chart_panel`.
Una carpeta de imágenes: `assets/illustrations/backgrounds/watercolors/mountains/sunrises`.
:::

::: section {#S1 heading="Archivos tocados"}
| archivo | prueba | motivo |
|---|---|---|
| `services/billing/invoice_generator_v2/build_monthly_summary_report.py` | `tests/billing/test_build_monthly_summary_report.py` | `frontend.components.dashboard_widgets.revenue_chart_panel` |
| `config/settings/production_overrides.local.yaml` | `tests/config/test_production_overrides_loader.py` | `scripts/deploy-release-candidate-to-staging.sh` |
| `config/settings/production_overrides.local.yaml` | `averyveryverylongunbreakablefilenamewithoutanyseparators` | `tests/config/test_production_overrides_loader.py` |

| `md_body.py` | `spec_build.py` | nota |
|---|---|---|
| `invoice_generator_v2.py` | `summary_report_test.py` | una nota larga en prosa que ocupa sitio y aprieta las otras columnas de la tabla |

- Corte de la semana del informe: `01/10/2026`
- Corte de la semana del informe y: `02/10/2026`
- Corte de la semana del informe y y: `03/10/2026`
- Corte de la semana del informe y y y: `04/10/2026`
- Corte de la semana del informe y y y y: `05/10/2026`
- Corte de la semana del informe y y y y y: `06/10/2026`
- Corte de la semana del informe y y y y y y: `07/10/2026`
- Corte de la semana del informe y y y y y y y: `08/10/2026`
- Corte de la semana del informe y y y y y y y y: `09/10/2026`
- Corte de la semana del informe y y y y y y y y y: `10/10/2026`
- Corte de la semana del informe y y y y y y y y y y: `11/10/2026`
- Corte de la semana del informe y y y y y y y y y y y: `12/10/2026`
- Corte de la semana del informe y y y y y y y y y y y y: `13/10/2026`
- Corte de la semana del informe y y y y y y y y y y y y y: `14/10/2026`
- Corte de la semana del informe y y y y y y y y y y y y y y: `15/10/2026`
- Corte de la semana del informe y y y y y y y y y y y y y y y: `16/10/2026`
- En una lista: `services/billing/invoice_generator_v2/build_monthly_summary_report.py`

| n | archivo | estado | nota |
|---|---|---|---|
| 1 | `spec_build.py` | listo | una nota larga en prosa que ocupa sitio y aprieta las otras columnas de la tabla |
| 2 | `md_body.py` | listo | otra nota larga en prosa que ocupa sitio y aprieta las otras columnas de la tabla |

```
python3 services/billing/invoice_generator_v2/build_monthly_summary_report.py
```
:::
