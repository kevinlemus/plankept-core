# Plankept

Desktop companion tool that converts large PDF plan sets into optimised JPG images for takeoff software.

## Overview
- Java backend using Apache PDFBox and Spark for a simple HTTP API.
- Angular frontend with drag-and-drop UI and progress indicator.
- Packaged with jPackage to produce a Windows `.exe` with heap capped at 512MB.

## Development

### Landing page

A separate single-page Angular marketing site lives in the `landing/` folder.
It uses the same dark industrial look as the application and can be built with
standard Angular commands:

```powershell
cd landing
npm install    # first time only
npm run build   # outputs static files to landing/dist/landing
npm start       # run development server on http://localhost:4200
```

The landing page is independent from the converter app; its download buttons
can be wired to the packaged installer once it’s published.

### Backend

Requirements: JDK 17+, Maven

From workspace root:
```sh
cd backend
mvn package
# jar will be created in target/plankept-backend-0.1.0-SNAPSHOT.jar
```

The server can also serve the built Angular frontend if you place the production output
in `frontend/dist/frontend`. To build the frontend:
```
cd frontend
npm run build
```
Then start the backend jar; requests to `/` will return the frontend index.html and
static assets.

Run in CLI mode:
```sh
java -jar target/plankept-backend-0.1.0-SNAPSHOT.jar path/to/file.pdf watermark
```

Start HTTP server (default port 4567):
```sh
java -jar target/plankept-backend-0.1.0-SNAPSHOT.jar
```

### Frontend

Requirements: Node 18+, npm

From workspace root:
```sh
cd frontend
npm install
npm run build   # produce production files in dist/
npm start       # runs development server (opens http://localhost:4200)
```

The frontend communicates with the backend at `http://localhost:4567/convert`.

### Packaging

A helper PowerShell script (`package.ps1`) is provided to bundle the backend

> **Note:** if you want a proper Windows installer (MSI/EXE) instead of the
> app-image bundle, install the [WiX Toolset](https://wixtoolset.org/) version
> 3.0 or later and ensure its `bin` directory (containing `candle.exe` /
> `light.exe`) is on your `PATH`. The script will automatically detect WiX and
> switch to `--type msi`.

jar together with the frontend assets and a minimal Java runtime. It will
invoke `jpackage` with a set of `jlink` options that strip debug information,
compress classes, and exclude header/man pages, keeping the final bundle under
100 MB. The script also detects whether the WiX toolset is available on your
PATH; if WiX is installed it will produce an MSI installer, otherwise it falls
back to a portable **app-image** bundle (runtime + executable).  

For the app-image case the launcher is just the stock Java executable and
jpackage ignores the `--icon` argument, which results in the default
Amazon/Corretto coffee‑cup icon. the packaging script attempts to patch the
icon afterwards by downloading a small helper tool (`rcedit`) and running it
on the generated `.exe`.

> **Caveat:** the app-image launcher is produced with a digital signature from
> the JDK which usually prevents any post‑build modifications. on many systems
> the patch step will therefore fail with an "Unable to commit changes" error
> – the tool will print a warning explaining this. in that case you'll still
> see the Corretto icon unless you either install WiX (see above) or manually
> rebuild using a signed executable you control.  Thus WiX remains the
> reliable way to obtain a correctly‑branded installer; the little patching
> logic is merely a best‑effort fallback for developer convenience.
>
> The packaging script now attempts to help you even when WiX isn't
> pre-installed: it will download a small portable WiX binaries bundle into
> `tools/wix` and add that `bin` folder to the PATH for the duration of the
> run. this means you can produce an MSI on any machine without manually
> installing WiX. the download is about 14 MB and will be cached under the
> project directory for subsequent runs.

Run the script from the workspace root once the frontend build has been
produced. The script will copy the Angular dist files into the backend
resources and automatically invoke Maven to rebuild the jar before calling
`jpackage`, so you don't need to manually run `mvn package` unless you
've made other code changes.

### Local testing of the landing page
If you want to exercise the "Download Free" button as a real user, you can
serve the landing build locally and provide the installer yourself:

1. Build the main application (`npm run build` in `frontend` and `.
   package.ps1`).
2. Copy the resulting `dist\Plankept-1.0.msi` (or EXE) into
   `landing/public/` (the landing project already treats `public/**` as
   static assets, so anything placed here is served at the root).
   _Note:_ after the packaging script runs it will do this copy automatically
   when building an MSI/EXE, so you can skip this step in the future.
3. Build the landing page:
   ```powershell
   cd landing
   npm run build
   ```
4. Start a simple static server from the workspace root, for example:
   ```powershell
   python -m http.server 8000
   ```
5. Visit `http://localhost:8000/landing/dist/landing/browser` in a browser.
   the download button will point to `assets/Plankept-1.0.msi`, and clicking
   it should fetch the installer you just copied.

Alternatively you can run `npm install -g serve` and `serve landing/dist/landing/browser`.
This approach keeps the download link working both locally and in production
without hard‑coding any absolute URL.

```powershell
# generate frontend assets
cd frontend
npm install        # only needed once
npm run build
# then package; it will rebuild the backend jar for you
powershell -ExecutionPolicy Bypass -File package.ps1
```

You can override the default jar path, application name, icon, etc., by passing
parameters to `package.ps1`. The resulting output appears in the `dist/`
directory.

The bundled executable launches the same HTTP server as when running the jar
directly; static files are served from the embedded frontend build and the heap
is capped at 512 MB via `-Xmx512m`.

When the user double-clicks the `.exe`, the server will start and the default
browser will automatically open to `http://localhost:4567/` once the service
is ready (a small health-check loop ensures a 2‑second delay so the page loads
immediately).

## Configuration

The backend reads `application.properties` from classpath:
```properties
output.dpi=150
watermark.text=PlanKept Trial
```

## Notes
- DPI is fixed at 150 for 4K monitors and to avoid upload limits.
- Processing is strictly sequential to avoid memory bloat.
- Output folder is created next to source PDF and opened automatically on Windows.
- Filenames are zero-padded to preserve order.

```