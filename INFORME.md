# Informe: Implementación de Despliegue Progresivo con Argo Rollouts (Canary y Blue Green)

**Asignatura:** Procesos de Software  
**Estudiante:** Mauricio Mora  
**Fecha:** 15/12/2026  
**Repositorio GitHub:** https://github.com/Mauro0407/despliegue-progresivo-argo  

---

## 1. Introducción

En la entrega continua de software moderno, actualizar una aplicación en producción sustituyendo todas las instancias al mismo tiempo expone a la totalidad de los usuarios a posibles fallos de regresión, errores de configuración o degradación de rendimiento. Para mitigar este riesgo se emplean mecanismos de despliegue progresivo (*progressive delivery*), los cuales permiten exponer una nueva versión de forma controlada, verificar su comportamiento y revertir los cambios de manera rápida ante cualquier anomalía.

En el presente proyecto se diseña, configura y valida un entorno práctico en Kubernetes utilizando **Argo Rollouts**, aplicando tanto la estrategia **Canary** (con incrementos escalonados del 20 %, pausas temporales y puntos de aprobación manual) como la estrategia **Blue Green** (validación aislada en un entorno *preview* antes de conmutar el tráfico productivo). Además, se incorpora un script de muestreo HTTP para cuantificar objetivamente la distribución real del tráfico y se demuestra el procedimiento completo de **rollback** frente a una versión defectuosa simulada.

---

## 2. Objetivos

### Objetivo general

Implementar y validar un mecanismo de despliegue progresivo en Kubernetes mediante Argo Rollouts, aplicando las estrategias Canary y Blue Green para liberar nuevas versiones de una aplicación web sin afectar abruptamente a los usuarios, incorporando promoción manual y reversión controlada ante fallos.

### Objetivos específicos

1. Reemplazar el recurso nativo `Deployment` por recursos declarativos `Rollout` (`argoproj.io/v1alpha1`) para habilitar el control fino de etapas de liberación.
2. Configurar una estrategia **Canary** con incrementos graduales de 20 % en 20 %, alternando pausas indefinidas para aprobación manual y ventanas de pausa temporizadas de 3 minutos para validación en ejecución.
3. Implementar una estrategia **Blue Green** con servicios separados para producción (`portal-bg-activo`) y verificación previa (`portal-bg-preview`), bloqueando la promoción automática.
4. Demostrar el procedimiento de **rollback** (`abort` y `undo`) frente a una imagen con errores HTTP 500 simulados, contrastando el alcance del impacto en ambas estrategias.

---

## 3. Fundamentos

### Limitaciones del `Deployment` estándar frente a `Rollout`

El objeto `Deployment` nativo de Kubernetes únicamente soporta dos modos de actualización: `Recreate` y `RollingUpdate`. Aunque `RollingUpdate` sustituye los Pods de forma paulatina respetando `maxSurge` y `maxUnavailable`, carece de mecanismos para:

- Detener la liberación en un porcentaje específico de tráfico (por ejemplo, 20 % o 60 %).
- Esperar un tiempo determinado o una aprobación humana explícita entre etapas.
- Aislar la nueva revisión en un servicio de pruebas antes de exponerla a los usuarios reales.
- Ejecutar una reversión semántica gestionada por estados (`Paused`, `Degraded`, `Healthy`) mediante un controlador especializado.

**Argo Rollouts** introduce el CRD (*Custom Resource Definition*) `Rollout`, el cual sustituye al `Deployment` y orquesta directamente los `ReplicaSet` asociados a cada revisión de la aplicación.

### Estrategias y mecanismos clave

- **Canary:** Libera la versión candidata hacia una fracción reducida del tráfico y avanza en escalones sucesivos. Cuando no se utiliza un *service mesh* ni un *Ingress Controller* avanzado, el controlador ajusta el peso modificando la proporción de Pods entre la revisión estable y la revisión canary detrás de un mismo `Service`.
- **Blue Green:** Mantiene simultáneamente la revisión actual (atendiendo el servicio activo) y la revisión nueva completa (expuesta solo en el servicio de *preview*). Al aprobarse la validación, el controlador reasigna instantáneamente el selector del servicio activo hacia el hash del nuevo `ReplicaSet`.
- **Promoción manual:** Se logra con pasos `pause: {}` en Canary o `autoPromotionEnabled: false` en Blue Green; el despliegue permanece detenido hasta ejecutar `kubectl argo rollouts promote` (o aprobar desde el dashboard).
- **`abort` vs `undo`:** Son acciones complementarias. `abort` detiene de inmediato el avance del despliegue, elimina los Pods de la revisión fallida y redirige todo el tráfico a la revisión estable, dejando el Rollout en estado `Degraded` (`RolloutAborted`) porque la especificación declarada sigue apuntando a la imagen defectuosa. Posteriormente, `undo` restaura la especificación del Rollout a una revisión anterior válida para que recupere el estado `Healthy`.

---

## 4. Entorno

El laboratorio está diseñado para ejecutarse localmente sobre el clúster Kubernetes integrado de **Docker Desktop** en Windows, lo que permite acceder a los servicios `NodePort` directamente mediante `localhost` sin túneles adicionales.

| Componente | Especificación / Versión |
|---|---|
| Sistema operativo | Windows (`____`, `windows/amd64`) |
| Docker | `29.10.1` (`build c48360f`) |
| Clúster Kubernetes (Docker Desktop) | `v1.36.1` (nodo `docker-desktop`) |
| Cliente `kubectl` | `v1.36.1` (`Kustomize v5.8.1`) |
| Git | `2.56.0.windows.3` |
| Argo Rollouts (controlador en clúster) | Pod en estado `Running` (`namespace: argo-rollouts`, instalado desde `latest`) |
| Plugin `kubectl argo rollouts` | `v1.11.0+4087e5c` |

> *Nota:* Si desea precisar la edición exacta de Windows (por ejemplo, Windows 11), complete el marcador `____` en la primera fila.

![Captura 1 – Versiones de Docker, kubectl, Git y clúster Kubernetes](capturas/01-entorno-versiones.png)

![Captura 2 – Repositorio público en GitHub](capturas/02-repositorio-github.png)

![Captura 3 – Pods del controlador de Argo Rollouts y CRDs registrados](capturas/03-controlador-argo.png)

![Captura 4 – Verificación del plugin kubectl argo rollouts](capturas/04-plugin-argo.png)

---

## 5. Diseño de la solución

Todos los objetos del ejercicio se agrupan en el namespace dedicado `despliegue-progresivo`, etiquetado con `responsable: mauricio-mora`.

### Inventario de recursos Kubernetes

| Recurso | Nombre | Tipo / Estrategia | Puerto / Exposición | Archivo |
|---|---|---|---|---|
| `Namespace` | `despliegue-progresivo` | Aislamiento del laboratorio | – | `manifiestos/00-namespace.yaml` |
| `Rollout` | `portal-canary` | Canary (5 réplicas) | Contenedor `8080` (`web`) | `manifiestos/canary/rollout-canary.yaml` |
| `Service` | `portal-canary-svc` | `NodePort` | `localhost:31080` | `manifiestos/canary/svc-canary.yaml` |
| `Rollout` | `portal-bluegreen` | Blue Green (2 réplicas) | Contenedor `8080` (`web`) | `manifiestos/blue-green/rollout-bluegreen.yaml` |
| `Service` | `portal-bg-activo` | `NodePort` (producción) | `localhost:31081` | `manifiestos/blue-green/svc-activo.yaml` |
| `Service` | `portal-bg-preview` | `NodePort` (verificación) | `localhost:31082` | `manifiestos/blue-green/svc-preview.yaml` |

### Imágenes de contenedor utilizadas

Se emplea la aplicación de demostración `argoproj/rollouts-demo`, la cual renderiza en navegador una cuadrícula donde cada recuadro refleja el color de la réplica que respondió la petición HTTP a `/color`, permitiendo observar visualmente y mediante script el reparto real del tráfico.

| Versión | Imagen | Comportamiento esperado |
|---|---|---|
| **v1** (estable inicial) | `argoproj/rollouts-demo:green` | Respuestas HTTP 200 en color verde |
| **v2** (nueva liberación) | `argoproj/rollouts-demo:orange` | Respuestas HTTP 200 en color naranja |
| **Defectuosa** (simulada) | `argoproj/rollouts-demo:bad-purple` | Genera errores HTTP 500 para validar el rollback |

### Etiquetado dinámico por rol (`rol`)

Argo Rollouts inyecta etiquetas personalizadas según el papel que cumple cada `ReplicaSet` durante una transición:

- En Canary: `canaryMetadata.labels.rol: canary` y `stableMetadata.labels.rol: estable`.
- En Blue Green: `activeMetadata.labels.rol: activo` y `previewMetadata.labels.rol: preview`.

Esto facilita inspeccionar en consola qué Pods atienden cada rol mediante `kubectl get pods -n despliegue-progresivo -L rol`.

---

## 6. Implementación

### 6.1 Rollout Canary (`manifiestos/canary/rollout-canary.yaml`)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: portal-canary
  namespace: despliegue-progresivo
  labels:
    app: portal-canary
    responsable: mauricio-mora
spec:
  replicas: 5
  revisionHistoryLimit: 4
  minReadySeconds: 5
  selector:
    matchLabels:
      app: portal-canary
  template:
    metadata:
      labels:
        app: portal-canary
    spec:
      containers:
        - name: portal
          image: argoproj/rollouts-demo:green
          ports:
            - name: web
              containerPort: 8080
          readinessProbe:
            httpGet:
              path: /
              port: web
            initialDelaySeconds: 3
            periodSeconds: 5
          resources:
            requests:
              cpu: 10m
              memory: 32Mi
            limits:
              cpu: 150m
              memory: 96Mi
  strategy:
    canary:
      canaryMetadata:
        labels:
          rol: canary
      stableMetadata:
        labels:
          rol: estable
      maxSurge: "20%"
      maxUnavailable: 0
      steps:
        - setWeight: 20
        - pause: {}
        - setWeight: 40
        - pause:
            duration: 3m
        - setWeight: 60
        - pause: {}
        - setWeight: 80
        - pause:
            duration: 3m
        - setWeight: 100
```

Aspectos técnicos relevantes de esta configuración:

- **`replicas: 5`:** Al existir 5 réplicas bajo `portal-canary-svc`, cada Pod representa exactamente el 20 % de los endpoints activos, haciendo coincidir el peso lógico (`setWeight`) con el conteo de Pods.
- **`maxSurge: "20%"` y `maxUnavailable: 0`:** Garantizan que durante el cambio de réplicas no se pierda capacidad de atención (cero Pods indisponibles simultáneamente) y se cree como máximo 1 Pod adicional en transición.
- **`readinessProbe` y `minReadySeconds: 5`:** Aseguran que un Pod nuevo no reciba tráfico ni cuente como listo hasta responder correctamente en el puerto `web` y mantenerse estable durante 5 segundos.
- **`canaryMetadata` / `stableMetadata`:** Aplican la etiqueta `rol` para distinguir de inmediato Pods estables y canary.
- **`steps`:** Alternan `pause: {}` (espera indefinida para promoción manual en 20 % y 60 %) y `pause: {duration: 3m}` (ventana temporizada de 3 minutos en 40 % y 80 % para observación manual).

### 6.2 Rollout Blue Green (`manifiestos/blue-green/rollout-bluegreen.yaml`)

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Rollout
metadata:
  name: portal-bluegreen
  namespace: despliegue-progresivo
  labels:
    app: portal-bluegreen
    responsable: mauricio-mora
spec:
  replicas: 2
  revisionHistoryLimit: 4
  minReadySeconds: 5
  selector:
    matchLabels:
      app: portal-bluegreen
  template:
    metadata:
      labels:
        app: portal-bluegreen
    spec:
      containers:
        - name: portal
          image: argoproj/rollouts-demo:green
          ports:
            - name: web
              containerPort: 8080
          readinessProbe:
            httpGet:
              path: /
              port: web
            initialDelaySeconds: 3
            periodSeconds: 5
          resources:
            requests:
              cpu: 10m
              memory: 32Mi
            limits:
              cpu: 150m
              memory: 96Mi
  strategy:
    blueGreen:
      activeService: portal-bg-activo
      previewService: portal-bg-preview
      autoPromotionEnabled: false
      scaleDownDelaySeconds: 90
      activeMetadata:
        labels:
          rol: activo
      previewMetadata:
        labels:
          rol: preview
```

Aspectos técnicos relevantes de esta configuración:

- **`autoPromotionEnabled: false`:** Detiene obligatoriamente el despliegue en estado `Paused` (`BlueGreenPause`) hasta que el operador ejecute una promoción manual.
- **`scaleDownDelaySeconds: 90`:** Conserva levantados los Pods de la versión anterior durante 90 segundos después de promover la nueva revisión, posibilitando un regreso inmediato si surgiera un incidente post-corte.
- **`activeMetadata` / `previewMetadata`:** Etiquetan los Pods con `rol: activo` o `rol: preview` para verificación rápida.

---

## 7. Ejecución Canary

### Tabla de etapas configuradas

| Etapa | Peso v2 (`orange`) | Pods v1 / v2 | Pausa configurada | Mecanismo de avance |
|---|---|---|---|---|
| 1 | 20 % | 4 / 1 | Indefinida (`pause: {}`) | Promoción manual (`promote`) |
| 2 | 40 % | 3 / 2 | 3 minutos (`duration: 3m`) | Automático al vencer el temporizador |
| 3 | 60 % | 2 / 3 | Indefinida (`pause: {}`) | Promoción manual (`promote`) |
| 4 | 80 % | 1 / 4 | 3 minutos (`duration: 3m`) | Automático al vencer el temporizador |
| 5 | 100 % | 0 / 5 | – | Cierre de liberación (`Healthy`) |

### 7.1 Despliegue inicial de v1 (`green`)

Al aplicar por primera vez `manifiestos/00-namespace.yaml` y `manifiestos/canary/`, Argo Rollouts crea la revisión 1 con 5 Pods ejecutando `argoproj/rollouts-demo:green`. Al tratarse de la revisión inicial, no existen versiones previas contra las cuales graduar el tráfico, por lo que pasa directamente al 100 % con estado `Healthy`. En `http://localhost:31080` toda la cuadrícula se muestra verde.

![Captura 5 – Rollout portal-canary v1 (argoproj/rollouts-demo:green) con 5 réplicas](capturas/05-canary-v1-estable.png)

![Captura 6 – Aplicación v1 (green) en el navegador](capturas/06-canary-v1-navegador.png)

### 7.2 Liberación progresiva de v2 (`orange`)

Al actualizar la imagen a `argoproj/rollouts-demo:orange` en `manifiestos/canary/rollout-canary.yaml`, registrar el commit de v2 y aplicar el manifiesto:

1. **Etapa 20 % (pausa manual 1):** Se levanta 1 Pod con etiqueta `rol=canary` (`orange`) frente a los Pods `rol=estable` (`green`), quedando en `Paused` mientras el navegador muestra la aparición inicial de respuestas `orange` junto a `green`.
2. **Etapa 40 % (pausa de 3 minutos):** Tras ejecutar `kubectl argo rollouts promote portal-canary -n despliegue-progresivo`, el controlador escala a 2 Pods `orange` y 3 Pods `green`, iniciando el conteo regresivo de 3 minutos para validar manualmente.
3. **Etapa 60 % (pausa manual 2):** Al concluir los 3 minutos, el Rollout avanza a 3 Pods `orange` y 2 `green` y vuelve a detenerse indefinidamente en espera de la segunda aprobación manual.
4. **Etapa 80 % (pausa de 3 minutos) y cierre al 100 %:** Al promover nuevamente, sube a 4 Pods `orange` y 1 `green` durante 3 minutos, y finalmente consolida las réplicas en `orange` como revisión `stable`.

![Captura 7 – Paso 20 % con pods etiquetados por rol (estable y canary)](capturas/07-canary-20-pausa.png)

![Captura 8 – Distribución visual en el navegador al 20 % (green y orange)](capturas/08-canary-20-medicion.png)

![Captura 9 – Vista en el navegador durante la transición al 40 %](capturas/09-canary-40-pausa-3m.png)

![Captura 10 – Respuestas orange en la etapa del 60 %](capturas/10-canary-60-pausa.png)

![Captura 11 – Aplicación al 80 % en el navegador](capturas/11-canary-80-navegador.png)

![Captura 12 – Revisión estable de portal-canary en estado Healthy](capturas/12-canary-100-completo.png)

### 7.3 Simulación de versión defectuosa (`bad-purple`) y rollback

Para simular una liberación errónea se actualiza la imagen a `argoproj/rollouts-demo:bad-purple`. El Rollout inicia la revisión nueva y se detiene automáticamente en el primer escalón (20 %), de modo que solo 1 Pod ejecuta la versión defectuosa mientras las réplicas estables continúan atendiendo con `orange`.

Al ejecutar el muestreo HTTP con `scripts/medir-trafico.ps1` (50 peticiones a `http://localhost:31080/color`), se comprobó cuantitativamente que el fallo quedó acotado al entorno del 20 %:

- `orange`: 39 peticiones (**78 %**)
- `error-500`: 8 peticiones (**16 %**)
- `purple`: 3 peticiones (**6 %**)

En total, un 22 % del tráfico (11 de 50 peticiones) alcanzó el Pod `bad-purple`, mientras que el 78 % restante continuó respondiendo con normalidad desde `orange`. Ante la detección de errores HTTP 500 se ejecuta la secuencia de reversión:

1. **`kubectl argo rollouts abort portal-canary -n despliegue-progresivo`:** Corta el tráfico hacia el Pod defectuoso y devuelve el 100 % de las peticiones a `orange`, dejando el Rollout en estado `Degraded` (`RolloutAborted`).
2. **`kubectl argo rollouts undo portal-canary -n despliegue-progresivo`:** Revierte la especificación del recurso hacia la revisión estable (`orange`), recuperando el funcionamiento normal.

![Captura 13 – Medición con medir-trafico.ps1 ante bad-purple al 20 % (78 % orange, 16 % error-500, 6 % purple)](capturas/13-canary-fallida-20.png)

![Captura 14 – Estado Degraded tras ejecutar abort en portal-canary](capturas/14-canary-abort.png)

![Captura 15 – Transición de recuperación tras ejecutar undo en portal-canary](capturas/15-canary-undo.png)

![Captura 16 – Vista del dashboard de Argo Rollouts (v1.11.0+4087e5c)](capturas/16-dashboard.png)

---

## 8. Ejecución Blue Green

### 8.1 Despliegue inicial de v1 (`green`)

Al aplicar `manifiestos/blue-green/`, se crean 2 Pods con `argoproj/rollouts-demo:green`. Tanto `portal-bg-activo` (`http://localhost:31081`) como `portal-bg-preview` (`http://localhost:31082`) apuntan inicialmente a la misma revisión verde.

![Captura 17a – Servicio activo (portal-bg-activo) con v1 green](capturas/17-bg-v1.png)

![Captura 17b – Servicio preview (portal-bg-preview en localhost:31082) con v1 green](capturas/17b-bg-v1-preview.png)

### 8.2 Publicación de v2 (`orange`) en preview y promoción manual

Al cambiar la imagen a `argoproj/rollouts-demo:orange` y aplicar `manifiestos/blue-green/rollout-bluegreen.yaml`:

- Argo Rollouts crea un segundo `ReplicaSet` con 2 Pods etiquetados `rol=preview`.
- El servicio `portal-bg-preview` (`31082`) pasa a mostrar `orange`, mientras `portal-bg-activo` (`31081`) continúa sirviendo `green` a los usuarios gracias a `autoPromotionEnabled: false`.
- Tras validar en `preview` que v2 responde sin errores, se ejecuta `kubectl argo rollouts promote portal-bluegreen -n despliegue-progresivo`. El selector de `portal-bg-activo` conmuta de forma instantánea hacia `orange` y los Pods `green` permanecen vivos durante 90 segundos (`scaleDownDelaySeconds: 90`) antes de ser eliminados.

![Captura 18 – Rollout portal-bluegreen en pausa con preview orange](capturas/18-bg-preview-pausa.png)

![Captura 19 – Comparación lado a lado entre activo (green) y preview (orange)](capturas/19-bg-activo-vs-preview.png)

![Captura 20 – Servicio activo sirviendo orange tras promoción manual](capturas/20-bg-promovido.png)

### 8.3 Versión defectuosa (`bad-purple`) y rollback en Blue Green

Al desplegar `argoproj/rollouts-demo:bad-purple` sobre `portal-bluegreen`, la versión con errores queda completamente confinada al servicio `portal-bg-preview` (`31082`). Los usuarios conectados a `portal-bg-activo` (`31081`) no perciben ninguna falla porque la promoción manual nunca se autoriza.

Con `kubectl argo rollouts abort portal-bluegreen -n despliegue-progresivo` seguido de `kubectl argo rollouts undo portal-bluegreen -n despliegue-progresivo`, los Pods defectuosos se retiran y el recurso retorna a `Healthy` manteniendo `orange` en producción.

![Captura 21 – Versión bad-purple aislada en preview con errores](capturas/21-bg-fallida-preview.png)

![Captura 22 – Recuperación a estado Healthy tras abort y undo en Blue Green](capturas/22-bg-rollback.png)

---

## 9. Matriz de cumplimiento de los 7 requisitos del documento

| # | Condición obligatoria | Implementación realizada | Archivo / Comando | Evidencia |
|---|---|---|---|---|
| 1 | Utilizar un recurso `Rollout` en lugar de un `Deployment` | Ambos despliegues declaran `kind: Rollout` (`argoproj.io/v1alpha1`) | `manifiestos/canary/rollout-canary.yaml`, `manifiestos/blue-green/rollout-bluegreen.yaml` | Capturas 5, 16, 17 |
| 2 | Configurar la estrategia Canary con incrementos de 20 % | `replicas: 5` y pasos `setWeight` 20 → 40 → 60 → 80 → 100 | `manifiestos/canary/rollout-canary.yaml` | Capturas 7, 8, 9, 10, 11, 12 |
| 3 | Configurar pausas entre las etapas de despliegue | Un paso `pause` intercalado después de cada `setWeight` | `manifiestos/canary/rollout-canary.yaml` | Capturas 7, 9, 10 |
| 4 | Configurar una duración de pausa que permita validar manualmente cada versión | `pause: { duration: 3m }` en 40 % y 80 %, además de pausas indefinidas en 20 % y 60 % | `manifiestos/canary/rollout-canary.yaml` | Capturas 7, 9, 10 |
| 5 | Utilizar imágenes de contenedor diferenciadas para v1 y v2 | v1 `argoproj/rollouts-demo:green`, v2 `argoproj/rollouts-demo:orange` (y `bad-purple` para fallo) | Manifiestos y commits en Git | Capturas 6, 12, 19, 23 |
| 6 | Implementar un mecanismo de promoción manual | `pause: {}` en Canary y `autoPromotionEnabled: false` en Blue Green + `kubectl argo rollouts promote` | Manifiestos y CLI / Dashboard | Capturas 7, 10, 18, 20 |
| 7 | Demostrar cómo ejecutar un rollback | Simulación con `bad-purple` + ejecución de `abort` y `undo` en Canary y Blue Green | `kubectl argo rollouts abort` / `undo` | Capturas 13, 14, 15, 21, 22 |

El historial de Git conserva la trazabilidad de cada versión liberada (commit inicial de v1 con `green` y commits de promoción a v2 con `orange`):

![Captura 23 – Historial de commits en Git (v1 y v2)](capturas/23-git-log.png)

---

## 10. Comparación Canary vs Blue Green

| Criterio | Estrategia Canary | Estrategia Blue Green |
|---|---|---|
| **Exposición progresiva** | Gradual por escalones (20 %, 40 %, 60 %, 80 %, 100 %) | 0 % en producción durante pruebas (`preview`); 100 % al promover |
| **Consumo adicional de recursos** | Bajo (`maxSurge: "20%"` agrega 1 Pod extra en transición) | Alto (duplica los Pods completos durante la validación previa) |
| **Alcance ante una versión fallida** | Acotado al porcentaje del escalón activo (20 % en el primer paso) | Nulo para usuarios si el fallo se detecta en `preview` |
| **Tiempo de liberación total** | Mayor, debido a las pausas de validación entre escalones | Rápido tras aprobar el entorno `preview` |
| **Mecanismo de reversión** | `abort` + `undo` para cortar tráfico del escalón canary | `abort` + `undo` antes de promover, o cambio inmediato al `ReplicaSet` previo dentro de `scaleDownDelaySeconds` |

---

## 11. Problemas y soluciones

| Problema encontrado | Causa | Solución aplicada |
|---|---|---|
| Clúster no disponible al ejecutar `kubectl` | Kubernetes deshabilitado por defecto en Docker Desktop | Activar **Enable Kubernetes** en Settings de Docker Desktop y seleccionar `kubectl config use-context docker-desktop` |
| Error `metadata.annotations: Too long` al instalar Argo Rollouts | Los CRDs superan el límite de anotación `last-applied-configuration` con `kubectl apply` estándar | Instalar usando `kubectl apply --server-side` |
| Comando `kubectl argo` no reconocido | El ejecutable del plugin no está en una ruta incluida en el `PATH` | Descargar `kubectl-argo-rollouts-windows-amd64`, renombrarlo a `kubectl-argo-rollouts.exe` y moverlo a una carpeta del `PATH` |
| Error en PowerShell al usar `grep` | `grep` es una utilidad POSIX no disponible por defecto en PowerShell | Sustituir `grep` por el cmdlet nativo `Select-String` |
| El navegador siempre muestra un único color al probar con `port-forward` | `kubectl port-forward` enlaza la conexión TCP a un único Pod fijo en lugar de pasar por el `Service` | Acceder mediante el `NodePort` del `Service` en `http://localhost:31080` (y deshabilitar *keep-alive* al muestrear con `scripts/medir-trafico.ps1`) |

---

## 12. Conclusiones

1. El uso de recursos `Rollout` en lugar de `Deployment` permite gobernar el ciclo de vida de una actualización mediante pesos, pausas y estados observables, superando las limitaciones del `RollingUpdate` convencional.
2. En la estrategia **Canary**, combinar pasos de `setWeight` de 20 % con pausas indefinidas y pausas de 3 minutos brindó control efectivo sobre la exposición: frente a la imagen defectuosa `bad-purple`, el impacto quedó contenido al 20 % del tráfico antes de ejecutar el rollback.
3. En **Blue Green**, deshabilitar la promoción automática (`autoPromotionEnabled: false`) permitió verificar la versión `orange` y detectar la versión `bad-purple` en `portal-bg-preview` sin afectar a ningún usuario conectado a `portal-bg-activo`.
4. Separar `abort` (corte inmediato del tráfico hacia la revisión defectuosa) y `undo` (alineación de la especificación del `Rollout` con la última revisión estable) garantiza una recuperación ordenada y reproducible en ambos escenarios.

---

## 13. Referencias

- Argo Project. *Argo Rollouts – Documentation*. https://argo-rollouts.readthedocs.io/en/stable/
- Argo Project. *Getting Started with Argo Rollouts*. https://argo-rollouts.readthedocs.io/en/stable/getting-started/
- Argo Project. *Canary Deployment Strategy*. https://argo-rollouts.readthedocs.io/en/stable/features/canary/
- Argo Project. *BlueGreen Deployment Strategy*. https://argo-rollouts.readthedocs.io/en/stable/features/bluegreen/
- Argo Project. *Kubectl Argo Rollouts Plugin*. https://argo-rollouts.readthedocs.io/en/stable/features/kubectl-plugin/
