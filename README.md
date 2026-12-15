# Despliegue Progresivo en Kubernetes con Argo Rollouts (Canary y Blue Green)

**Autor:** Mauricio Mora  
**Repositorio:** https://github.com/Mauro0407/despliegue-progresivo-argo  

Proyecto de implementación y validación de entrega progresiva (*progressive delivery*) en Kubernetes mediante **Argo Rollouts**, aplicando las estrategias **Canary** (escalones de 20 % con pausas combinadas y promoción manual) y **Blue Green** (aislamiento en `preview` antes de conmutar el servicio activo), junto con pruebas de simulación de fallos y **rollback**.

---

## Estructura del repositorio

```text
.
├── manifiestos/
│   ├── 00-namespace.yaml                 # Namespace "despliegue-progresivo"
│   ├── canary/
│   │   ├── rollout-canary.yaml           # Rollout portal-canary (5 réplicas, pasos 20/40/60/80/100)
│   │   └── svc-canary.yaml               # Service NodePort 31080
│   └── blue-green/
│       ├── rollout-bluegreen.yaml        # Rollout portal-bluegreen (autoPromotionEnabled: false)
│       ├── svc-activo.yaml               # Service productivo NodePort 31081
│       └── svc-preview.yaml              # Service de verificación NodePort 31082
├── scripts/
│   └── medir-trafico.ps1                 # Script PowerShell para muestrear reparto en /color
├── capturas/                             # Evidencias fotográficas para el informe
├── GUIA.md                               # Procedimiento completo en Docker Desktop + captura a captura
├── INFORME.md                            # Informe técnico estructurado
└── README.md
```

---

## Versiones e imágenes utilizadas

Se utiliza la imagen `argoproj/rollouts-demo`, cuya interfaz web muestra en tiempo real qué versión atiende cada petición.

| Versión | Imagen | Propósito |
|---|---|---|
| **v1** (inicial) | `argoproj/rollouts-demo:green` | Versión estable inicial |
| **v2** (nueva) | `argoproj/rollouts-demo:orange` | Nueva versión liberada progresivamente |
| **Defectuosa** | `argoproj/rollouts-demo:bad-purple` | Simulación de fallos HTTP 500 para demostrar rollback |

---

## Cumplimiento de requisitos obligatorios

| # | Requisito | Implementación |
|---|---|---|
| 1 | Recurso `Rollout` en lugar de `Deployment` | `kind: Rollout` en `manifiestos/canary/rollout-canary.yaml` y `manifiestos/blue-green/rollout-bluegreen.yaml` |
| 2 | Estrategia Canary con incrementos de 20 % | `replicas: 5` y pasos `setWeight` 20 → 40 → 60 → 80 → 100 |
| 3 | Pausas entre etapas | Paso `pause` intercalado tras cada incremento |
| 4 | Duración de pausa para validar manualmente | `pause: { duration: 3m }` en 40 % y 80 %, más pausas indefinidas en 20 % y 60 % |
| 5 | Imágenes diferenciadas para v1 y v2 | `:green` (v1) y `:orange` (v2) |
| 6 | Promoción manual | `pause: {}` en Canary y `autoPromotionEnabled: false` en Blue Green (`kubectl argo rollouts promote`) |
| 7 | Demostración de rollback | Simulación con `:bad-purple` y reversión mediante `abort` + `undo` |

---

## Etapas configuradas en Canary (`portal-canary`)

| Etapa | Peso v2 (`orange`) | Pods v1 / v2 | Pausa | Avance |
|---|---|---|---|---|
| 1 | 20 % | 4 / 1 | Indefinida | Promoción manual |
| 2 | 40 % | 3 / 2 | 3 minutos | Automático tras la pausa |
| 3 | 60 % | 2 / 3 | Indefinida | Promoción manual |
| 4 | 80 % | 1 / 4 | 3 minutos | Automático tras la pausa |
| 5 | 100 % | 0 / 5 | – | Completo (`Healthy`) |

---

## Inicio rápido (Docker Desktop + Kubernetes)

```powershell
# 1. Instalar Argo Rollouts
kubectl create namespace argo-rollouts
kubectl apply --server-side -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml

# 2. Desplegar v1 (green)
kubectl apply -f manifiestos/00-namespace.yaml
kubectl apply -f manifiestos/canary/
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo --watch

# 3. Medir reparto de tráfico en http://localhost:31080
.\scripts\medir-trafico.ps1 -Url http://localhost:31080 -Peticiones 50

# 4. Promover manualmente cuando esté en pausa
kubectl argo rollouts promote portal-canary -n despliegue-progresivo

# 5. Simular fallo y ejecutar rollback
kubectl argo rollouts set image portal-canary portal=argoproj/rollouts-demo:bad-purple -n despliegue-progresivo
kubectl argo rollouts abort portal-canary -n despliegue-progresivo
kubectl argo rollouts undo portal-canary -n despliegue-progresivo
```

Para la ejecución guiada completa (incluyendo Blue Green y las 23 capturas), consulta [GUIA.md](GUIA.md) e [INFORME.md](INFORME.md).
