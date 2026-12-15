# Guía paso a paso: Despliegue progresivo con Argo Rollouts en Docker Desktop

Esta guía describe el procedimiento completo para ejecutar el laboratorio de **Canary** y **Blue Green**, tomar las **23 capturas de pantalla** solicitadas en `INFORME.md` y exportar el informe final.

---

## 0. Requisitos previos y habilitación de Kubernetes

1. Instala (si aún no los tienes) **Docker Desktop**, **kubectl** y **Git**.
2. Abre **Docker Desktop**, ingresa a **Settings → Kubernetes**, marca **Enable Kubernetes** (modo *kubeadm*), aplica los cambios y espera a que el indicador inferior indique que el clúster está en ejecución.
3. En PowerShell, selecciona el contexto y comprueba versiones:

```powershell
kubectl config use-context docker-desktop
docker --version
kubectl version --client
kubectl get nodes
git --version
```

- **Captura requerida:** `capturas/01-entorno-versiones.png` (salida de las versiones y `kubectl get nodes`).

> **Nota alternativa (si prefieres minikube):** Si en lugar de Kubernetes de Docker Desktop usas `minikube`, arráncalo con `minikube start --cpus=2 --memory=4096`. En ese caso, para abrir cada servicio `NodePort` en Windows deberás dejar una terminal abierta por servicio ejecutando `minikube service <nombre-servicio> -n despliegue-progresivo --url` en lugar de usar `http://localhost:<puerto>` directamente.

---

## 1. Crear el repositorio en GitHub y subir el commit inicial (`v1`)

El repositorio local ya cuenta con el commit inicial `v1: rollouts canary y blue-green con imagen green`.

1. En GitHub (sesión de `Mauro0407`), crea un repositorio **público** llamado `despliegue-progresivo-argo` (sin inicializar README ni `.gitignore`, ya están en local).
2. Enlaza el remoto y sube la rama `main`:

```powershell
git remote add origin https://github.com/Mauro0407/despliegue-progresivo-argo.git
git push -u origin main
```

- **Captura requerida:** `capturas/02-repositorio-github.png` (página del repositorio público en GitHub mostrando los archivos subidos).

---

## 2. Instalar el controlador de Argo Rollouts

```powershell
kubectl create namespace argo-rollouts
kubectl apply --server-side -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
kubectl wait --for=condition=available deployment --all -n argo-rollouts --timeout=300s
kubectl get pods -n argo-rollouts
kubectl get crd | Select-String argoproj
```

> `--server-side` evita el error `metadata.annotations: Too long` al registrar los CRDs `rollouts` y `analysisruns`.

- **Captura requerida:** `capturas/03-controlador-argo.png` (Pods en `Running` dentro de `argo-rollouts` y lista de CRDs `argoproj`).

---

## 3. Instalar el plugin `kubectl argo rollouts` en Windows

Descarga el binario oficial y ubícalo en una carpeta incluida en tu `PATH` (por ejemplo, junto a `kubectl.exe` o en `C:\Windows\System32`):

```powershell
Invoke-WebRequest -Uri https://github.com/argoproj/argo-rollouts/releases/latest/download/kubectl-argo-rollouts-windows-amd64 -OutFile kubectl-argo-rollouts.exe
```

Verifica que funcione (anota también la versión del controlador y del plugin para completar la tabla de entorno de `INFORME.md`):

```powershell
kubectl argo rollouts version
```

- **Captura requerida:** `capturas/04-plugin-argo.png` (salida de `kubectl argo rollouts version`).

---

## 4. Abrir el dashboard de Argo Rollouts

En una terminal aparte (déjala abierta durante toda la práctica):

```powershell
kubectl argo rollouts dashboard -n despliegue-progresivo
```

Abre en el navegador **http://localhost:3100** (si aparece vacío, selecciona el namespace `despliegue-progresivo` arriba a la derecha).

---

# PARTE A: Estrategia CANARY (`portal-canary`)

## 5. Desplegar v1 (`green`)

```powershell
kubectl apply -f manifiestos/00-namespace.yaml
kubectl apply -f manifiestos/canary/
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
```

Espera a que muestre `Status: Healthy` con 5 Pods `argoproj/rollouts-demo:green`.

- **Captura requerida:** `capturas/05-canary-v1-estable.png` (salida de `kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo`).

Abre en el navegador **http://localhost:31080**: verás la cuadrícula llena de recuadros verdes.

- **Captura requerida:** `capturas/06-canary-v1-navegador.png` (navegador en `http://localhost:31080` mostrando v1 verde).

> No uses `kubectl port-forward` para probar el balanceo, ya que conecta a un único Pod fijo y no reflejará la proporción real entre versiones.

---

## 6. Liberar progresivamente v2 (`orange`)

En otra terminal deja el seguimiento en vivo:

```powershell
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo --watch
```

Edita `manifiestos/canary/rollout-canary.yaml` y cambia la línea de imagen de `green` a `orange`:

```yaml
          image: argoproj/rollouts-demo:orange
```

Registra el cambio en Git y aplícalo al clúster:

```powershell
git add manifiestos/canary/rollout-canary.yaml
git commit -m "v2: canary pasa a orange"
git push
kubectl apply -f manifiestos/canary/rollout-canary.yaml
```

### Etapa 1: 20 % + pausa indefinida (promoción manual 1)

El Rollout crea 1 Pod `orange` (`rol=canary`) y conserva 4 Pods `green` (`rol=estable`), deteniéndose en `Paused` (`SetWeight: 20`).

Verifica los Pods con su etiqueta de rol y ejecuta el script de medición:

```powershell
kubectl get pods -n despliegue-progresivo -L rol
.\scripts\medir-trafico.ps1 -Url http://localhost:31080 -Peticiones 50
```

- **Captura requerida:** `capturas/07-canary-20-pausa.png` (estado del Rollout en pausa al 20 % y `kubectl get pods -n despliegue-progresivo -L rol`).
- **Captura requerida:** `capturas/08-canary-20-medicion.png` (salida de `.\scripts\medir-trafico.ps1` mostrando ~20 % `orange` y ~80 % `green`).

*(Anota el porcentaje exacto en `INFORME.md`.)*

Promueve manualmente al siguiente escalón:

```powershell
kubectl argo rollouts promote portal-canary -n despliegue-progresivo
```

### Etapa 2: 40 % + pausa de 3 minutos

El Rollout escala a 2 Pods `orange` y 3 `green` e inicia la pausa temporizada de 3 minutos para validación manual. Puedes observar el contador y volver a medir tráfico:

```powershell
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
.\scripts\medir-trafico.ps1 -Url http://localhost:31080 -Peticiones 50
```

- **Captura requerida:** `capturas/09-canary-40-pausa-3m.png` (Rollout al 40 % mostrando el tiempo restante de la pausa de 3 minutos).

*(Anota el porcentaje obtenido en `INFORME.md`.)*

### Etapa 3: 60 % + pausa indefinida (promoción manual 2)

Al cumplirse los 3 minutos, el Rollout avanza automáticamente a 3 Pods `orange` y 2 `green` (60 %) y vuelve a pausarse esperando aprobación manual.

```powershell
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
.\scripts\medir-trafico.ps1 -Url http://localhost:31080 -Peticiones 50
```

- **Captura requerida:** `capturas/10-canary-60-pausa.png` (Rollout detenido en el 60 % esperando promoción manual).

*(Anota el porcentaje obtenido en `INFORME.md`.)*

Promueve manualmente por segunda vez:

```powershell
kubectl argo rollouts promote portal-canary -n despliegue-progresivo
```

### Etapa 4: 80 % + pausa de 3 minutos

El Rollout sube a 4 Pods `orange` y 1 `green` durante 3 minutos. Recarga **http://localhost:31080** en el navegador (el naranja ya domina claramente la cuadrícula).

- **Captura requerida:** `capturas/11-canary-80-navegador.png` (navegador en `http://localhost:31080` mostrando ~80 % naranja y ~20 % verde).

### Etapa 5: 100 % (`Healthy`)

Al finalizar los 3 minutos, los 5 Pods quedan en `argoproj/rollouts-demo:orange` como revisión estable.

```powershell
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
```

- **Captura requerida:** `capturas/12-canary-100-completo.png` (Rollout `portal-canary` al 100 % en estado `Healthy`).

---

## 7. Simular versión defectuosa (`bad-purple`) y rollback en Canary

Lanza una actualización defectuosa desde línea de comandos:

```powershell
kubectl argo rollouts set image portal-canary portal=argoproj/rollouts-demo:bad-purple -n despliegue-progresivo
```

El despliegue se detiene en el primer escalón (20 %): solo 1 de 5 Pods tiene `bad-purple`, mientras el navegador muestra algunos recuadros morados/con borde de error y `medir-trafico.ps1` reporta `error-500`.

```powershell
.\scripts\medir-trafico.ps1 -Url http://localhost:31080 -Peticiones 50
```

- **Captura requerida:** `capturas/13-canary-fallida-20.png` (navegador y/o salida de `medir-trafico.ps1` evidenciando errores al 20 % con `bad-purple`).

Ejecuta **abort** para cortar inmediatamente el tráfico hacia el Pod fallido:

```powershell
kubectl argo rollouts abort portal-canary -n despliegue-progresivo
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
```

Verás que el Rollout queda en `Degraded` (`RolloutAborted`) y los 5 Pods estables (`orange`) atienden el 100 % de las peticiones.

- **Captura requerida:** `capturas/14-canary-abort.png` (estado `Degraded / RolloutAborted` tras ejecutar `abort`).

Ejecuta **undo** para alinear la especificación con la revisión anterior (`orange`):

```powershell
kubectl argo rollouts undo portal-canary -n despliegue-progresivo
kubectl argo rollouts get rollout portal-canary -n despliegue-progresivo
```

- **Captura requerida:** `capturas/15-canary-undo.png` (Rollout recuperado en estado `Healthy` con `orange`).

Toma también una captura del dashboard en **http://localhost:3100** mostrando los Rollouts gestionados:

- **Captura requerida:** `capturas/16-dashboard.png` (dashboard de Argo Rollouts en `http://localhost:3100`).

---

# PARTE B: Estrategia BLUE GREEN (`portal-bluegreen`)

## 8. Desplegar v1 (`green`)

```powershell
kubectl apply -f manifiestos/blue-green/
kubectl argo rollouts get rollout portal-bluegreen -n despliegue-progresivo
```

Abre dos pestañas en el navegador:
- **Producción (`portal-bg-activo`):** http://localhost:31081
- **Verificación previa (`portal-bg-preview`):** http://localhost:31082

Al inicio ambos muestran la aplicación en verde (`green`).

- **Captura requerida:** `capturas/17-bg-v1.png` (estado inicial de `portal-bluegreen` con v1 `green`).

---

## 9. Publicar v2 (`orange`) en preview y promover manualmente

Edita `manifiestos/blue-green/rollout-bluegreen.yaml` cambiando la imagen a `orange`:

```yaml
          image: argoproj/rollouts-demo:orange
```

Haz commit, sube y aplica el manifiesto:

```powershell
git add manifiestos/blue-green/rollout-bluegreen.yaml
git commit -m "v2: blue-green pasa a orange"
git push
kubectl apply -f manifiestos/blue-green/rollout-bluegreen.yaml
kubectl argo rollouts get rollout portal-bluegreen -n despliegue-progresivo
kubectl get pods -n despliegue-progresivo -L rol
```

Verás `Status: Paused` (`BlueGreenPause`), 2 Pods con `rol=activo` (`green`) y 2 Pods con `rol=preview` (`orange`).

- **Captura requerida:** `capturas/18-bg-preview-pausa.png` (Rollout en `BlueGreenPause` y Pods separados por `rol=activo` / `rol=preview`).

Coloca lado a lado las dos pestañas del navegador (`http://localhost:31081` en verde y `http://localhost:31082` en naranja):

- **Captura requerida:** `capturas/19-bg-activo-vs-preview.png` (pestañas de activo en verde y preview en naranja lado a lado).

Aprueba la promoción manual:

```powershell
kubectl argo rollouts promote portal-bluegreen -n despliegue-progresivo
kubectl argo rollouts get rollout portal-bluegreen -n despliegue-progresivo
```

Recarga **http://localhost:31081**: ahora el servicio activo muestra `orange` al 100 %.

- **Captura requerida:** `capturas/20-bg-promovido.png` (servicio activo sirviendo `orange` tras `promote`).

---

## 10. Simular versión defectuosa (`bad-purple`) y rollback en Blue Green

Publica la imagen fallida:

```powershell
kubectl argo rollouts set image portal-bluegreen portal=argoproj/rollouts-demo:bad-purple -n despliegue-progresivo
```

Recarga `http://localhost:31082` (`preview`): aparecerán errores y recuadros morados, mientras `http://localhost:31081` (`activo`) sigue intacto en naranja.

- **Captura requerida:** `capturas/21-bg-fallida-preview.png` (`bad-purple` con errores aislado únicamente en `preview`).

Ejecuta el rollback (`abort` + `undo`):

```powershell
kubectl argo rollouts abort portal-bluegreen -n despliegue-progresivo
kubectl argo rollouts undo portal-bluegreen -n despliegue-progresivo
kubectl argo rollouts get rollout portal-bluegreen -n despliegue-progresivo
```

- **Captura requerida:** `capturas/22-bg-rollback.png` (Rollout `portal-bluegreen` de vuelta en `Healthy` con `orange`).

*(Opcional)* Si quisieras revertir una versión ya promovida a la revisión 1 (`green`):

```powershell
kubectl argo rollouts undo portal-bluegreen --to-revision=1 -n despliegue-progresivo
kubectl argo rollouts promote portal-bluegreen -n despliegue-progresivo
```

---

## 11. Captura del historial en Git

```powershell
git log --oneline
```

- **Captura requerida:** `capturas/23-git-log.png` (historial con el commit inicial de v1 y los commits de v2).

Sube las capturas nuevas al repositorio si quieres respaldarlas en GitHub:

```powershell
git add capturas/ INFORME.md
git commit -m "docs: agrega capturas de evidencia y completa informe"
git push
```

---

## 12. Cómo exportar `INFORME.md` a PDF o Word

Antes de exportar, verifica que las 23 imágenes estén guardadas dentro de `capturas/` con los nombres exactos y que hayas completado los espacios `____` en `INFORME.md`.

- **Opción A (PDF desde VS Code):** Instala la extensión **Markdown PDF** (`yzane.markdown-pdf`), abre `INFORME.md`, presiona `Ctrl + Shift + P` y ejecuta **Markdown PDF: Export (pdf)**.
- **Opción B (Word):** Abre `INFORME.md` en vista previa de VS Code (`Ctrl + Shift + V`), copia el contenido renderizado y pégalo en Microsoft Word (ajustando los saltos de página y el tamaño de las capturas), o utiliza LibreOffice / Pandoc si lo instalas (`pandoc INFORME.md -o INFORME.docx`).

---

## 13. Limpieza (opcional al finalizar)

```powershell
kubectl delete namespace despliegue-progresivo
```

---

## Solución rápida de inconvenientes

| Síntoma | Solución |
|---|---|
| `Unable to connect to the server` | Asegúrate de que Docker Desktop esté abierto y **Enable Kubernetes** esté en verde; ejecuta `kubectl config use-context docker-desktop`. |
| `metadata.annotations: Too long` al instalar Argo Rollouts | Usa `kubectl apply --server-side` como indica el paso 2. |
| `unknown command "argo"` | Verifica que `kubectl-argo-rollouts.exe` esté dentro de una carpeta del `PATH` y reinicia la terminal. |
| `no matches for kind "Rollout"` | Aún no instalaste Argo Rollouts o sus Pods no han terminado de arrancar en `argo-rollouts`. |
| `grep` no se reconoce en PowerShell | Utiliza `Select-String` en su lugar. |
| El navegador solo muestra un color usando `port-forward` | No uses `port-forward`; accede mediante `http://localhost:31080`, `31081` y `31082`. |
