package com.plankept;

import org.apache.pdfbox.pdmodel.PDDocument;
import org.apache.pdfbox.Loader;
import org.apache.pdfbox.rendering.ImageType;
import org.apache.pdfbox.rendering.PDFRenderer;

import javax.imageio.ImageIO;
import java.awt.*;
import java.awt.image.BufferedImage;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.text.DecimalFormat;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public class App {
    // last directory created by convert call (may be null)
    private static String lastOutputDir;
    private static final Map<String, Long> activeSessions = new ConcurrentHashMap<>();
    private static final ScheduledExecutorService sessionMonitor = Executors.newSingleThreadScheduledExecutor();
    private static final AtomicInteger activeConversions = new AtomicInteger();
    private static final AtomicBoolean shutdownRequested = new AtomicBoolean(false);
    private static final long SESSION_TIMEOUT_MILLIS = 15_000;
    private static final long SHUTDOWN_GRACE_MILLIS = 10_000;
    private static volatile long idleSince = -1L;
    private static spark.Service httpService;

    public static void main(String[] args) {
        // if any arguments supplied, run CLI mode for testing
        if (args.length > 0) {
            File pdf = new File(args[0]);
            boolean watermark = args.length > 1 && "watermark".equalsIgnoreCase(args[1]);
            try {
                processPdf(pdf, watermark);
                System.out.println("Finished processing: " + pdf.getName());
            } catch (IOException e) {
                e.printStackTrace();
            }
            return;
        }

        // otherwise start HTTP server for frontend to call
        startServer();
    }

    private static void startServer() {
        loadConfig();
        // start HTTP server
        spark.Service http = spark.Service.ignite().port(4567);
        httpService = http;
        // always serve from classpath resources; package.ps1 now copies only the
        // contents of the Angular `browser` folder directly under
        // `resources/frontend`, so a request for `/index.html` will resolve.
        http.staticFiles.location("/frontend");
        System.out.println("Serving static files from classpath /frontend (packaged)");

        http.after((req, res) -> {
            res.header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0");
            res.header("Pragma", "no-cache");
            res.header("Expires", "0");
        });

        // in development we may serve from the external build directory as well
        String projectRoot = System.getProperty("user.dir");
        Path distDir = Path.of(projectRoot).resolve("../frontend/dist/frontend/browser").normalize();
        if (Files.exists(distDir)) {
            http.staticFiles.externalLocation(distDir.toString());
            System.out.println("(dev) serving static files from " + distDir);
        }

        // redirect root to index and catch-all for client-side routing
        http.get("/", (req, res) -> {
            res.redirect("/index.html");
            return null;
        });
        http.notFound((req, res) -> {
            // if a static asset isn't found, serve index for SPA routing
            res.type("text/html");
            return App.class.getResourceAsStream("/frontend/index.html");
        });
        http.post("/convert", (req, res) -> {
            String watermarkParam = req.queryParams("watermark");
            boolean watermark = "true".equalsIgnoreCase(watermarkParam);
            // multipart form data
            req.attribute("org.eclipse.jetty.multipartConfig", new javax.servlet.MultipartConfigElement("./"));
            javax.servlet.http.Part filePart = req.raw().getPart("file");
            String submittedName = filePart.getSubmittedFileName();
            Path temp = Files.createTempFile("upload", ".pdf");
            try (java.io.InputStream in = filePart.getInputStream()) {
                Files.copy(in, temp, StandardCopyOption.REPLACE_EXISTING);
            }
            // stream status back to client
            res.raw().setContentType("text/plain;charset=utf-8");
            activeConversions.incrementAndGet();
            try (java.io.PrintWriter pw = res.raw().getWriter()) {
                String outDir = processPdf(temp.toFile(), watermark, pw);
                pw.println();
                pw.flush();
                res.status(200);
                return outDir;
            } finally {
                activeConversions.decrementAndGet();
            }
        });

        http.post("/session/open", (req, res) -> {
            touchSession(req.queryParams("sessionId"));
            res.status(204);
            return "";
        });

        http.post("/session/ping", (req, res) -> {
            touchSession(req.queryParams("sessionId"));
            res.status(204);
            return "";
        });

        http.post("/session/close", (req, res) -> {
            removeSession(req.queryParams("sessionId"));
            res.status(204);
            return "";
        });

        // endpoint to trigger explorer opening (use last output if none provided)
        http.get("/open", (req, res) -> {
            String dir = req.queryParams("dir");
            if (dir == null) {
                dir = lastOutputDir;
            }
            if (dir != null) {
                launchFolder(dir);
            }
            return "";
        });

        http.exception(Exception.class, (e, req, res) -> {
            res.status(500);
            res.body(e.toString());
        });
        System.out.println("Server started on http://localhost:4567");
        startSessionMonitor();
        // spawn a background thread to open the browser once the server is
        // reachable; wait up to a few seconds with a small sleep loop.
        openBrowserWhenReady();
    }

    private static void touchSession(String sessionId) {
        if (sessionId == null || sessionId.isBlank()) {
            return;
        }
        activeSessions.put(sessionId, System.currentTimeMillis());
        idleSince = -1L;
    }

    private static void removeSession(String sessionId) {
        if (sessionId == null || sessionId.isBlank()) {
            return;
        }
        activeSessions.remove(sessionId);
    }

    private static void startSessionMonitor() {
        sessionMonitor.scheduleAtFixedRate(() -> {
            long now = System.currentTimeMillis();
            activeSessions.entrySet().removeIf(entry -> now - entry.getValue() > SESSION_TIMEOUT_MILLIS);

            if (!activeSessions.isEmpty() || activeConversions.get() > 0) {
                idleSince = -1L;
                return;
            }

            if (idleSince < 0) {
                idleSince = now;
                return;
            }

            if (now - idleSince >= SHUTDOWN_GRACE_MILLIS) {
                requestShutdown();
            }
        }, 5, 5, TimeUnit.SECONDS);
    }

    private static void requestShutdown() {
        if (!shutdownRequested.compareAndSet(false, true)) {
            return;
        }

        new Thread(() -> {
            try {
                System.out.println("No active browser session detected. Shutting down PlanKept.");
                if (httpService != null) {
                    httpService.stop();
                    httpService.awaitStop();
                }
            } catch (Exception ignored) {
            } finally {
                sessionMonitor.shutdownNow();
                System.exit(0);
            }
        }, "shutdown-thread").start();
    }

    private static void openBrowserWhenReady() {
        new Thread(() -> {
            try {
                int attempts = 0;
                while (attempts < 20) {
                    try {
                        new java.net.URL("http://localhost:4567/").openConnection().connect();
                        break;
                    } catch (IOException ex) {
                        Thread.sleep(200);
                        attempts++;
                    }
                }
                if (Desktop.isDesktopSupported()) {
                    Desktop.getDesktop().browse(new java.net.URI("http://localhost:4567/"));
                }
            } catch (Exception ignored) {
            }
        }, "browser-opener").start();
    }

    private static void loadConfig() {
        try (var stream = App.class.getResourceAsStream("/application.properties")) {
            if (stream != null) {
                var props = new java.util.Properties();
                props.load(stream);
                dpi = Integer.parseInt(props.getProperty("output.dpi", "150"));
                watermarkText = props.getProperty("watermark.text", watermarkText);
            }
        } catch (IOException e) {
            System.err.println("Failed to load configuration, using defaults: " + e);
        }
    }

    private static int dpi = 150;
    private static String watermarkText = "PlanKept Trial";

    // CLI-friendly overload without progress writer
    public static String processPdf(File pdfFile, boolean watermark) throws IOException {
        return processPdf(pdfFile, watermark, null);
    }

    public static String processPdf(File pdfFile, boolean watermark, java.io.PrintWriter progress) throws IOException {
        if (!pdfFile.exists() || !pdfFile.canRead()) {
            throw new IOException("Cannot read input file: " + pdfFile);
        }
        Path folder = createOutputFolder(pdfFile);
        try (PDDocument document = Loader.loadPDF(pdfFile)) {
            PDFRenderer renderer = new PDFRenderer(document);
            int pages = document.getNumberOfPages();
            DecimalFormat fmt = new DecimalFormat("000");
            // inform client of total pages
            if (progress != null) {
                progress.println("START " + pages);
                progress.flush();
            }
            for (int i = 0; i < pages; i++) {
                BufferedImage image = renderer.renderImageWithDPI(i, dpi, ImageType.RGB);
                if (watermark) {
                    putWatermark(image, watermarkText);
                }
                String name = "Page_" + fmt.format(i + 1) + ".jpg";
                File out = folder.resolve(name).toFile();
                ImageIO.write(image, "jpg", out);
                if (progress != null) {
                    progress.println("PAGE " + (i+1));
                    progress.flush();
                }
                System.out.println("Wrote " + out.getAbsolutePath());
            }
        }
        // remember folder so open endpoint can later use it
        lastOutputDir = folder.toAbsolutePath().toString();
        // auto open folder on Windows
        if (System.getProperty("os.name").toLowerCase().contains("win")) {
            Runtime.getRuntime().exec(new String[]{"explorer.exe", folder.toAbsolutePath().toString()});
        }
        return lastOutputDir;
    }

    private static Path createOutputFolder(File pdfFile) throws IOException {
        Path parent = pdfFile.toPath().getParent();
        if (parent == null) {
            parent = Path.of(System.getProperty("user.dir"));
        }
        String base = pdfFile.getName();
        if (base.toLowerCase().endsWith(".pdf")) {
            base = base.substring(0, base.length() - 4);
        }
        String folderName = base + "_Optimized";
        Path folder = parent.resolve(folderName);
        if (!Files.exists(folder)) {
            Files.createDirectory(folder);
        }
        return folder;
    }

    private static void putWatermark(BufferedImage img, String text) {
        Graphics2D g = img.createGraphics();
        // choose font size proportional to image width
        int fontSize = img.getWidth() / 10;
        g.setFont(new Font(Font.SANS_SERIF, Font.BOLD, fontSize));
        FontMetrics fm = g.getFontMetrics();
        int w = fm.stringWidth(text);
        int h = fm.getHeight();
        int x = (img.getWidth() - w) / 2;
        int y = (img.getHeight() - h) / 2 + fm.getAscent();
        g.setColor(new Color(249, 115, 22, 0.35f));
        g.drawString(text, x, y);
        g.dispose();
    }

    // helper used by /open endpoint
    private static void launchFolder(String dir) throws IOException {
        if (System.getProperty("os.name").toLowerCase().contains("win")) {
            Runtime.getRuntime().exec(new String[]{"explorer.exe", dir});
        }
    }
}