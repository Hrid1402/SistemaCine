package infracost

import rego.v1

# Presupuesto mensual maximo permitido (en USD) antes de bloquear el despliegue
max_monthly_cost := 250.0

deny contains msg if {
  cost := to_number(input.totalMonthlyCost)
  cost > max_monthly_cost
  msg := sprintf(
    "Presupuesto excedido: el costo mensual estimado ($%.2f USD) supera el limite permitido de $%.2f USD.",
    [cost, max_monthly_cost]
  )
}
