#!/bin/bash
# MAVIS // VOID DECK - writes the Android app around mavis_void_deck.html (run by GitHub Actions)
set -e
mkdir -p "."
mkdir -p "."
mkdir -p "."
mkdir -p "app"
mkdir -p "app/src/main"
mkdir -p "app/src/main/java/com/sean/voiddeck"
mkdir -p "app"
mkdir -p "app/src/main/res/mipmap-mdpi"
mkdir -p "app/src/main/res/mipmap-hdpi"
mkdir -p "app/src/main/res/mipmap-xhdpi"
mkdir -p "app/src/main/res/mipmap-xxhdpi"
mkdir -p "app/src/main/res/mipmap-xxxhdpi"
cat > 'settings.gradle' <<'VDEOF'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories { google(); mavenCentral() }
}
rootProject.name = "VoidDeck"
include ':app'
VDEOF
cat > 'build.gradle' <<'VDEOF'
plugins { id 'com.android.application' version '8.5.2' apply false }
VDEOF
cat > 'gradle.properties' <<'VDEOF'
org.gradle.jvmargs=-Xmx3g -Dfile.encoding=UTF-8
android.useAndroidX=false
android.nonTransitiveRClass=true
VDEOF
cat > 'app/build.gradle' <<'VDEOF'
plugins { id 'com.android.application' }
android {
    namespace 'com.sean.voiddeck'
    compileSdk 34
    defaultConfig {
        applicationId 'com.sean.voiddeck'
        minSdk 26
        targetSdk 34
        versionCode((System.getenv('GITHUB_RUN_NUMBER') ?: '1').toInteger())
        versionName '1.0.' + (System.getenv('GITHUB_RUN_NUMBER') ?: '0')
    }
    signingConfigs {
        vd { storeFile file('vd.jks'); storePassword 'voiddeck'; keyAlias 'vd'; keyPassword 'voiddeck' }
    }
    buildTypes {
        debug { signingConfig signingConfigs.vd }
        release { signingConfig signingConfigs.vd; minifyEnabled false }
    }
    compileOptions { sourceCompatibility JavaVersion.VERSION_17; targetCompatibility JavaVersion.VERSION_17 }
}
VDEOF
cat > 'app/src/main/AndroidManifest.xml' <<'VDEOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" />
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION" />
    <uses-permission android:name="android.permission.VIBRATE" />
    <uses-permission android:name="android.permission.READ_MEDIA_AUDIO" />
    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />
    <queries>
        <intent><action android:name="android.intent.action.TTS_SERVICE" /></intent>
    </queries>
    <application
        android:label="Void Deck"
        android:icon="@mipmap/ic_launcher"
        android:hardwareAccelerated="true"
        android:largeHeap="true"
        android:theme="@android:style/Theme.Black.NoTitleBar.Fullscreen">
        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTask"
            android:screenOrientation="sensorLandscape"
            android:windowSoftInputMode="adjustResize"
            android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize|keyboard|keyboardHidden|navigation|uiMode|density">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>
    </application>
</manifest>
VDEOF
cat > 'app/src/main/java/com/sean/voiddeck/MainActivity.java' <<'VDEOF'
package com.sean.voiddeck;

import android.Manifest;
import android.app.Activity;
import android.content.ContentUris;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.media.AudioManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Vibrator;
import android.provider.MediaStore;
import android.speech.tts.TextToSpeech;
import android.view.View;
import android.view.WindowManager;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

/* MAVIS // VOID DECK
   The deck itself is the HTML page in assets/index.html. This activity shows it full screen and gives it:
   - the phone's own voice (AndroidTTS.speak)
   - your MP3 / M4A files, served to the page at https://voiddeck.app/media/<id>
   - a map tile cache, so every area you have seen (or saved) works with no signal */
public class MainActivity extends Activity {
    static final String HOST = "voiddeck.app";
    static final int REQ_LOC = 1, REQ_AUDIO = 2;

    WebView wv;
    TextToSpeech tts;
    volatile boolean ttsOk = false;
    File tileDir;
    final ExecutorService pool = Executors.newFixedThreadPool(6);
    final AtomicInteger pfTotal = new AtomicInteger(0), pfDone = new AtomicInteger(0), pfFail = new AtomicInteger(0);
    volatile int pfGen = 0;
    final Map<Long, String[]> media = new HashMap<>();   // id -> {mime, size}

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        tileDir = new File(getFilesDir(), "tiles");
        tileDir.mkdirs();

        wv = new WebView(this);
        setContentView(wv);
        immersive();
        WebSettings s = wv.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setGeolocationEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setAllowFileAccess(false);
        s.setCacheMode(WebSettings.LOAD_DEFAULT);

        wv.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest req) {
                return intercept(req);
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest req) {
                return !HOST.equals(req.getUrl().getHost());
            }
        });
        wv.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback cb) {
                cb.invoke(origin, true, false);
            }

            @Override
            public void onPermissionRequest(PermissionRequest req) {
                req.grant(req.getResources());
            }
        });
        wv.addJavascriptInterface(new Bridge(), "AndroidTTS");

        tts = new TextToSpeech(this, status -> {
            if (status == TextToSpeech.SUCCESS) {
                int r = tts.setLanguage(new Locale("en", "AU"));
                if (r < 0) tts.setLanguage(Locale.UK);
                ttsOk = true;
            }
        });

        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION}, REQ_LOC);
        }
        wv.loadUrl("https://" + HOST + "/index.html");
    }

    /* ---------------- requests from the page ---------------- */
    WebResourceResponse intercept(WebResourceRequest req) {
        Uri u = req.getUrl();
        String host = u.getHost();
        if (host == null) return null;
        try {
            if (HOST.equals(host)) {
                String path = u.getPath();
                if (path == null || path.equals("/")) path = "/index.html";
                if (path.startsWith("/media/")) return serveMedia(Long.parseLong(path.substring(7)), req.getRequestHeaders());
                InputStream in = getAssets().open(path.substring(1));
                return resp(mimeOf(path), 200, "OK", in);
            }
            if (!"GET".equalsIgnoreCase(req.getMethod())) return null;
            if (!host.equals("tiles.openfreemap.org") && !host.equals("unpkg.com")) return null;
            String p = u.getPath() == null ? "" : u.getPath();
            boolean netFirst = host.equals("tiles.openfreemap.org") && !p.contains(".");   // the map index changes weekly: fresh when online
            return cached(u.toString(), netFirst);
        } catch (Exception e) {
            return null;
        }
    }

    static String mimeOf(String p) {
        if (p.endsWith(".html")) return "text/html";
        if (p.endsWith(".js")) return "application/javascript";
        if (p.endsWith(".css")) return "text/css";
        if (p.endsWith(".png")) return "image/png";
        if (p.endsWith(".pbf")) return "application/x-protobuf";
        return "application/json";
    }

    static WebResourceResponse resp(String mime, int code, String reason, InputStream in) {
        Map<String, String> h = new HashMap<>();
        h.put("Access-Control-Allow-Origin", "*");
        h.put("Cache-Control", "no-cache");
        return new WebResourceResponse(mime, mime.startsWith("text") || mime.contains("json") || mime.contains("javascript") ? "utf-8" : null, code, reason, h, in);
    }

    WebResourceResponse cached(String url, boolean netFirst) {
        File f = new File(tileDir, sha1(url));
        String mime = mimeOf(url.split("\\?")[0]);
        if (netFirst || !f.exists()) {
            byte[] data = download(url);
            if (data != null) {
                writeFile(f, data);
                return resp(mime, 200, "OK", new ByteArrayInputStream(data));
            }
            if (!f.exists()) return resp(mime, 404, "Not Found", new ByteArrayInputStream(new byte[0]));
        }
        try {
            return resp(mime, 200, "OK", new FileInputStream(f));
        } catch (IOException e) {
            return null;
        }
    }

    static byte[] download(String url) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setConnectTimeout(8000);
            c.setReadTimeout(15000);
            c.setRequestProperty("User-Agent", "VoidDeck/1.0 (Android)");
            if (c.getResponseCode() != 200) return null;
            InputStream in = c.getInputStream();
            ByteArrayOutputStream bo = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) bo.write(buf, 0, n);
            in.close();
            return bo.toByteArray();
        } catch (Exception e) {
            return null;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    static void writeFile(File f, byte[] data) {
        try {
            File tmp = new File(f.getPath() + ".tmp");
            FileOutputStream o = new FileOutputStream(tmp);
            o.write(data);
            o.close();
            tmp.renameTo(f);
        } catch (IOException ignored) {
        }
    }

    static String sha1(String s) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-1");
            byte[] d = md.digest(s.getBytes("UTF-8"));
            StringBuilder sb = new StringBuilder();
            for (byte b : d) sb.append(String.format("%02x", b));
            return sb.toString();
        } catch (Exception e) {
            return Integer.toHexString(s.hashCode());
        }
    }

    /* ---------------- your music files ---------------- */
    WebResourceResponse serveMedia(long id, Map<String, String> hdr) throws IOException {
        Uri cu = ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id);
        String[] info = media.get(id);
        String mime = info != null ? info[0] : "audio/mpeg";
        long size = info != null ? Long.parseLong(info[1]) : -1;
        InputStream in = getContentResolver().openInputStream(cu);
        if (in == null) return null;
        String range = null;
        if (hdr != null) for (Map.Entry<String, String> e : hdr.entrySet())
            if ("range".equalsIgnoreCase(e.getKey())) range = e.getValue();
        Map<String, String> h = new HashMap<>();
        h.put("Accept-Ranges", "bytes");
        h.put("Access-Control-Allow-Origin", "*");
        if (range != null && range.startsWith("bytes=") && size > 0) {
            String[] p = range.substring(6).split("-", -1);
            long start = p[0].trim().isEmpty() ? 0 : Long.parseLong(p[0].trim());
            long end = (p.length > 1 && !p[1].trim().isEmpty()) ? Long.parseLong(p[1].trim()) : size - 1;
            if (end >= size) end = size - 1;
            if (start >= size) {
                in.close();
                h.put("Content-Range", "bytes */" + size);
                return new WebResourceResponse(mime, null, 416, "Range Not Satisfiable", h, new ByteArrayInputStream(new byte[0]));
            }
            long skipped = 0;
            while (skipped < start) {
                long k = in.skip(start - skipped);
                if (k <= 0) break;
                skipped += k;
            }
            h.put("Content-Range", "bytes " + start + "-" + end + "/" + size);
            h.put("Content-Length", String.valueOf(end - start + 1));
            return new WebResourceResponse(mime, null, 206, "Partial Content", h, in);
        }
        if (size > 0) h.put("Content-Length", String.valueOf(size));
        return new WebResourceResponse(mime, null, 200, "OK", h, in);
    }

    boolean hasAudioPerm() {
        String p = Build.VERSION.SDK_INT >= 33 ? Manifest.permission.READ_MEDIA_AUDIO : Manifest.permission.READ_EXTERNAL_STORAGE;
        return checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED;
    }

    String listMusic() {
        JSONArray out = new JSONArray();
        String[] cols = {MediaStore.Audio.Media._ID, MediaStore.Audio.Media.TITLE, MediaStore.Audio.Media.ARTIST, MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.DURATION, MediaStore.Audio.Media.MIME_TYPE, MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.DISPLAY_NAME, MediaStore.Audio.Media.DATA};
        Cursor c = null;
        try {
            c = getContentResolver().query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, cols, null, null, MediaStore.Audio.Media.TITLE + " ASC");
            if (c == null) return "[]";
            synchronized (media) {
                media.clear();
                while (c.moveToNext()) {
                    String name = c.getString(7) == null ? "" : c.getString(7).toLowerCase(Locale.ROOT);
                    if (!(name.endsWith(".mp3") || name.endsWith(".m4a") || name.endsWith(".aac") || name.endsWith(".mp4"))) continue;
                    long id = c.getLong(0);
                    String mime = c.getString(5) == null ? "audio/mpeg" : c.getString(5);
                    if (name.endsWith(".m4a") || name.endsWith(".mp4")) mime = "audio/mp4";
                    media.put(id, new String[]{mime, String.valueOf(c.getLong(6))});
                    String path = c.getString(8) == null ? "" : c.getString(8);
                    String folder = "";
                    int k = path.lastIndexOf('/');
                    if (k > 0) {
                        String dir = path.substring(0, k);
                        folder = dir.substring(dir.lastIndexOf('/') + 1);
                    }
                    JSONObject o = new JSONObject();
                    o.put("id", id);
                    o.put("title", c.getString(1) == null ? name : c.getString(1));
                    String artist = c.getString(2);
                    o.put("artist", artist == null || artist.equals("<unknown>") ? "" : artist);
                    o.put("album", c.getString(3) == null ? "" : c.getString(3));
                    o.put("dur", c.getLong(4));
                    o.put("folder", folder);
                    out.put(o);
                }
            }
        } catch (Exception e) {
            return "[]";
        } finally {
            if (c != null) c.close();
        }
        return out.toString();
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] res) {
        super.onRequestPermissionsResult(code, perms, res);
        if (code == REQ_AUDIO) {
            boolean ok = res.length > 0 && res[0] == PackageManager.PERMISSION_GRANTED;
            wv.evaluateJavascript("window.vdMusicPerm&&window.vdMusicPerm(" + ok + ")", null);
        }
    }

    /* ---------------- offline map saving ---------------- */
    void prefetch(String json) {
        final int gen = ++pfGen;
        try {
            JSONArray a = new JSONArray(json);
            pfTotal.set(a.length());
            pfDone.set(0);
            pfFail.set(0);
            for (int i = 0; i < a.length(); i++) {
                final String url = a.getString(i);
                pool.execute(() -> {
                    if (gen != pfGen) return;
                    File f = new File(tileDir, sha1(url));
                    if (f.exists()) { pfDone.incrementAndGet(); return; }
                    byte[] d = download(url);
                    if (d != null) { writeFile(f, d); pfDone.incrementAndGet(); } else pfFail.incrementAndGet();
                });
            }
        } catch (Exception ignored) {
        }
    }

    long dirBytes() {
        long n = 0;
        File[] fs = tileDir.listFiles();
        if (fs != null) for (File f : fs) n += f.length();
        return n;
    }

    /* ---------------- the bridge the page talks to (window.AndroidTTS) ---------------- */
    class Bridge {
        @JavascriptInterface public boolean ready() { return ttsOk; }
        @JavascriptInterface public boolean speaking() { return ttsOk && tts.isSpeaking(); }
        @JavascriptInterface public void speak(String text, boolean flush) {
            if (!ttsOk || text == null) return;
            tts.speak(text, flush ? TextToSpeech.QUEUE_FLUSH : TextToSpeech.QUEUE_ADD, null, "vd" + System.nanoTime());
        }
        @JavascriptInterface public void vibrate(int ms) {
            Vibrator v = (Vibrator) getSystemService(VIBRATOR_SERVICE);
            if (v != null) v.vibrate(ms);
        }
        @JavascriptInterface public boolean hasMusicPerm() { return hasAudioPerm(); }
        @JavascriptInterface public void askMusicPerm() {
            runOnUiThread(() -> {
                String p = Build.VERSION.SDK_INT >= 33 ? Manifest.permission.READ_MEDIA_AUDIO : Manifest.permission.READ_EXTERNAL_STORAGE;
                requestPermissions(new String[]{p}, REQ_AUDIO);
            });
        }
        @JavascriptInterface public String listMusic() { return hasAudioPerm() ? MainActivity.this.listMusic() : "[]"; }
        @JavascriptInterface public void prefetch(String json) { MainActivity.this.prefetch(json); }
        @JavascriptInterface public String prefetchStatus() { return pfDone.get() + "," + pfFail.get() + "," + pfTotal.get(); }
        @JavascriptInterface public void prefetchCancel() { pfGen++; }
        @JavascriptInterface public double cacheBytes() { return (double) dirBytes(); }
        @JavascriptInterface public void clearCache() {
            pfGen++;
            File[] fs = tileDir.listFiles();
            if (fs != null) for (File f : fs) f.delete();
        }
    }

    /* ---------------- full screen, keep running ---------------- */
    @SuppressWarnings("deprecation")
    void immersive() {
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY | View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) immersive();
    }

    @SuppressWarnings("deprecation")
    @Override
    public void onBackPressed() {
        moveTaskToBack(true);   // back button hides the deck instead of closing it
    }

    @Override
    protected void onDestroy() {
        if (tts != null) tts.shutdown();
        pool.shutdownNow();
        if (wv != null) wv.destroy();
        super.onDestroy();
    }
}
VDEOF
base64 -d > 'app/vd.jks' <<'VDEOF'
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
VDEOF
base64 -d > 'app/src/main/res/mipmap-mdpi/ic_launcher.png' <<'VDEOF'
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
gg==
VDEOF
base64 -d > 'app/src/main/res/mipmap-hdpi/ic_launcher.png' <<'VDEOF'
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
QmCC
VDEOF
base64 -d > 'app/src/main/res/mipmap-xhdpi/ic_launcher.png' <<'VDEOF'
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
VDEOF
base64 -d > 'app/src/main/res/mipmap-xxhdpi/ic_launcher.png' <<'VDEOF'
iVBORw0KGgoAAAANSUhEUgAAAJAAAACQCAYAAADnRuK4AABFy0lEQVR42u2dd5hV1bn/P2vtcvqZ
PkPvoCAgUlQEey9ojMbYYkuiyb2pJsYUcxM1uSlqElO8phfTrImJNfZYsIAiIB2kM8P0c+bUvfda
vz/2nmGAmWGAGUp+LJ9jfJ6cOWvtvb/7rd/3fUXUKNWGhJwDZXHNM//bxuTRHroAUoJSIEPQlhec
/dU4b6wwCZkapcA0IFUUfPbsPHd+KocsghQA4LhgVcB9f7P5+D0xTDRaw6G9/nP20hqkISHvCkpi
8I9vZDjysB0OY0O2IPjgN2O8stwkZGx/mI+fWuCHn85huBCcxT9MOTzwuM3HfxZFag3BYQ7t9Z+x
l9YgJMicA4mo5ulvpTn2KBevDaSx7TCZomDOLTGeWWSRtDRKbzvMJ04v8Iubs2gHUCDEtsPc/7jN
pXfGkPgolxLyLiSjmqdubzu010G+l7DAdUGWJTRPfrONaZM83BYwTFBegOSi4Pyvx3h+iUWJrXEV
WMFhbji9wP99MYuXBbHjYZ6wueKuGBFTYwj/QDlXUBLVPHV7mumT3EN7Hcx7haAtJzjvtjhi0d2G
njjew0tvf5hM+2He8w/jeP5hWoPD3PvFLF4OpN4RyRaX3xUjbPoiUop2JMOTt7cxY5KL2wqmdWiv
g3YvRzDna3FeWGIi9BNolQ9E03aHifP8e+bOhzmtwL03bX8Y1wOzLEDynTFCpu44TM4VlEQ0T30r
zfRJXjcXfmivg2uvbUCVqt0A6/yFW7Y/jNnDYRzXP8wDj/uHsTsdJu8KSqKKJ7+VZvrkbg5zaK+D
cK9tUk5Ksb0BdsHXYzy/ZPvDpHpAcrsOvewuH8lyOzGoeOr2NmYE9tWOhzm018G9F4DscP0C0fRc
J3TteBjVGckdYtDiijtjhHdAcrsO7UoMHtrr4N+rfckO128HA6wrJIvOBliZ7/pdfmd8Ox26zfVL
+0juQgwe2uvg3qvzMtsKgg9+o+fDqC6td9/12xnJ7a5fN0i+Jd6jyD2014G9145LzB6b0K+sNEna
2rfOO8UNunX9nrC5fCcxuPtu5qG9Dq69ulpCUKbjlsZTvYwbdHL9pP8D5FxBaVT1qEPn7EmM4tBe
B8xe3S0ZM3cDPI9bXH5ntEOHigDJJVHNE7dnuo0bzNnTANehvQ6IvXpaZnuupCNu8MXuXb8ddWhH
0On2PQxwHdrrgN9rV0t2zpUcCqYd2mt3wAMgoEx//FQ/S+tluw53d22A+Vna7pB8wS5iFN2F1g/t
dWDs1dslP3NOgV984VAw7dBeuw8eAKEfR+OC7oIfcvldXbt+PevQXQe4uopRHNrrwNhrd5epi3RY
6IeCaYeChLu7pBC+JeR0st4vvyvWZbj7yR506JzuknqndxNaP7TXAbXXni4TfGpi56BTeDeDTufv
RYDrwN6rG/f5oL+uvVNb2wFoex0a7RCDvQ067TkLbn/u5dM1n7gty/SJGrfFwDRBuyDDimyh014h
jesKDBnsdarDvTcW8DKGv5fUuJ7GKted2H0Hzz3c2yX0C+gHnrC47I54B5IBMq6gJOy7fsdMdim0
gmn63CEr3HXQSQpocwUfPaXAr27KUsyBVD57X6muQ+v7Zi8wBUgkbY6gJOry1LdbmH4UuCkwbb/K
QBvQ2AIf/EaYV5aalODhIPCkoKAEN5xZ4N6vOHj54IHqgEsVhb88bnHND5KETQCN1po2lwP6HvbF
Er//jK0/9pMohvRvsgY8DYMqFE/e1sa4yQpaA2WnAAPaUoILurjwghJ8fk6e730xBzn8HxPB/4bg
/n/6xp5tagz6d68H/mnzkbsShCxQ2iPnFVG6SEWF4slbFDMOj+KuG4bpJWHrOHSuDGEqti6ZwvJV
YVpGW3zgxsMAePiOFQyrzTF1vEBXvwdWBiE8VM27iGSOfy5Zz4fugqJO+QcQJpYIMaLK4Mnb2hg9
yTng7mFfLWFSqk0DDBHU+ghwFBwxxGPyWI9MWmCY/km1BmHDqnWS+etMkpbP/Ce4ENOA82Y4eACe
/1sAWoCn4Mk3LRRgSlD9tJcUEqUFj74BeZUHFFEjzmGxIUxJTOC/phzB9KFDKK4fguEk0cUwQpsI
LdFojIgGFJuHRRl87xgANn9iFQPX5kALvKLoeKJKOgjDo85pJqWaWZFdx2sty3itdTELU2upqWlg
whgPsiFilg0IPK3A0vv9HvYZgGJmqcavI+scnibnCbrbSwKxIIPfeeng77pbUUMjAqD27V4i+KaL
/9p6lFllzCqbxAeqTmBW2UTGRAZiWnEoSv9rIcDQPiEcD7QHQpIvpshkMqwZkeDon84E4M1PzWXU
2jRmxKYkVNbBYwDLD6DRflGBqPDyrM9v5fXGVdy/4WVeaJ1PM1sCkRAGQpgoIpbar/ewTwAUNUp1
NzwP/97qnZMfWvno72oZsvvNlNr55/ZmL8uQSCHIeQXyboaKUDnHlx3JedWzOaVsBiMjg0GaQZRU
Bj9YJO+mWZ2rZ0NuCyuym9mYq2VpZi2WDLMyt5H67GYYN5G6uS8BUD3zROSK9wiFSpgSG4XSiiq7
lCOTY6mykkxMjGKAVU5VqByM0LaDB7hOFRp4qWkhj9a/zAuN81iT3YgUNlEZRYAvlfbTPew3AB3I
SwqJANrcLBqHUdFhXD3oXD404CTGJ8b4YGnXx1rTVmzmjdRy5ra8x9yWhazObmRtvp6CVwTyvqGA
f/elEcL0CuixE3Hmve0DdfpUxMrFaDOC4+Y6ncQDTCxpU2OXMSwykONKJjC7bBLHlExgQGQACGPb
WYDGfB1/2/oKv9v4BK+2LAAEUSOGISSe9g62R3EQAUgA0kB4iqwqoHWRWaVT+OSwizir8mgqwjWg
Cv4DAzbntvBC09s8Vj+Xd1IrWJ5ZF6g4A0NYhKSFFBIZVIjr4NXVQqCdLHrcRLJvvemrjRlHI1Ys
BiuoGw8OJIK/U1pT1C6OcgAHEAwM1TAlOZYzyqdxTtVMxsWG+9JJOSBtlJvhheZ3+dXGf/BI3YsU
VZGonfTBptQhAPU1ekyl0TqFI2McERvBzWOu4cKq4zHNsP9QhIny8jzf/A73bX6aJ+rn0lBsBDSm
CBE2QkgEOnCxFd1ctpQQACj3xhsARI45pgNA3T1cgUAIEewBBVWkqAqAR9xIcEzpRK4ZfA7nV80k
GaoIzuyD/a2Wxdzx/n08XvsvJBbSSOChOkB9CEB7qa7Aoy3sIW74HKGLLmHF99MMzSVBFgGTxkIT
f9ryFPdtfop5rcsBl5CMYkvLlypadQ+Y7gB02CRy7/oSKHLk0Yjli3oEUFeAkkIgEDjaI+flAJfR
0WGcX30C/zXsQsbEhgeGDRAyGHXyEtb+9R70vLmEiGAL64BXa4Ylw988UA9nCoOMKlDw8vz3yCtp
/fkPqRtfQ2lacuK8Vlbrrdy64ud8ZtkPeaD2GTYXmombUUIyjECggrd4t94QIUC5UFKKd8Y5iKZW
zD/9EdHcBIa1vfuzi6XxJZ0EwkaIkIzQUEzxWsvb/GHT07zR+h4DI1WMcKv4y6wov/7yidScdxVf
flmzoHY+zW6aiBE+oOXQASmBBAJDSFJuC4fFRnLnETdyXugYfn96nGu/NJZ4TvG5y3/KL5+5lVo3
hS2jhKWNQqN0H9oPhhHYyl6fX5ujXXJeDing+gnX8Ow/7mHVCMlX76vl27+uY4WxgRvf+wGP179M
1EgE8a0DzzaSB5xIFBKNIuU28/EhFzJ35m85r2ImJARXP9vE1LlbSJca3D6nhBa3mWSoEkuYuNrr
+xvsuv6nD5dG42oPiSARLiOqi9x7VhWrRhnULG3k839eATHJuPAgHpv+I3424WaUdsl6eczAZjok
gXpQWWkvS0za/Hj8jVw77EK0m0OYEZZk1nDbuz/ksWEuuef/hUxEMc/5IMZzf0fbFeC5/XB32sPA
/XCLpES4GdTYCTj/fgldGsO+7Fom/vMV/mfaTZxXfhzayyHMGG81v8tHFt7K8sz7JMzkTnGjQzYQ
YAqTlJtmSmI0j027izNrTkC5WaQZ456193P5gq8xv7gee8sa1JDDcY87EjVqAuZf/uITgoXcQ5Ui
A4PXQAiJCAhSXf0jkYj279Ge0thzcAovT+Gue/BmTUY++QrWN77AWlnkLxseY3N+K2dWzcTUmsHh
aq4afA7rcrXMTy0lZIQPAWhHyZNyGzm/6kSenPETBocqAUWbV+Dji27nO2t+h8AiKsMoIZFvz8e7
4EPoo0ZDq4v56pNgxnolKQTSB0vg0rs6j6vzFFQbRZXF1XmUdvF0caePo3MUVIaiyuLhoHCRwkBi
IDvUi+6VbSWcFtxzP4zzra8iWnPY19+A2LKBkBkjJGzmtizgifrXmV0+hepwFZZWXDzkPCIInmh4
CVOGMITY7wa2ub+NZSEg5aa4fOB5/G7SLUg0SIN3Wpdw5cJbWdK2moSZRGmNq1wwI8jaVZj3/gLn
W1+GWBjMnt1rgUQIidYeRZ3F9fIIIQjJJJX2WOJGBUPDxyCFSYk5hIGh8XgduS0fFIYQtLpb2VxY
gCksNubnk3braHTWkPdacbWDKSxsGUUKC601mm6Mb63BMPE++AGwwfjTgxhvPYe2K1GBKk6apbyd
WsnM1z/GPeO/yJVD5lAstnDz2I9jSJuvr7wXVwtMae1X43q/2UDtcZK028p3x/03N4+9AafYimWX
8simJ7h84TdwtSZmRHA7x0IEoD10sgxdU4NcNh/Mki6kj69yNBpHZ3FUHkuGGRCaxPDI0YyInMCg
0BRKrMFEZAxTbGNNiG4N4E6dTTU42iPlrGdrcSlrc6+wLvcWG/PzyXrNGNuByds5mCBAR2y8Sy7D
ePkVxOolIMPbJa0MIXG1R85L8YURV3PnhC/guW0YVpIX61/l/LdvoqA8QtLeb3bRfgGQCCyINq+V
74z7NF8eez2FYgshM87/rLiH7675A4a0sITZzY0JYjXaASvmU+46A0cYeNqhoNowsBkQHs/hsTMZ
Hz+PIeEZRIIA43aYDP5baciqHYk4Aq0VYSOGFXCmdsxbigBUdYVlLM/8iyVtj7EhP4+c14wtY1gy
gtYK3Tln7nkI2tDE/BhTFwpp24uW5vyq2dx35K3EZQhpRnmp4Q3mzP8CBe1hS3u/SKL9AiDf5knx
3bGf5OZxN/jgsZLctORO7lz7e2Jmmc9n6UnDCxEE/VSnqLUPnLyXImZWMSZ6IseXfZphkWMIy9B2
UsTVkHa30uiso7G4jLriclqcDSgUm/Jvo9GdJJHA0w7V9uEkzAoMEWNY+GhKrMFU22NJmsMIyW2P
vx1MDcVlzG35FQvTD9PsrMMUYWwZQ2kvIJ6JbQ2ed2G/+fesiePLpvH49B8RFRaGGeWlhtc5/+0v
4WqFRPY+4n6wAsgWJi1uAzePvJbvHvElCoVGQlZJAJ4/kDQr8LoS+T1KNJ+bl1MtxIxKppdcxazS
T1Blj+4ELsh6RWoL77I2/zrL2h6nrriUjNtIUWU6dJNAYIlI12EhXURpFyEESmssESJilFBpj2N0
9CTGRk9hYGgKpVYZmm1J+Da3ibdTf+aV5nuoKywjbCQwhI3Suxd6sIRFq9vM7NIpPD79R8SkhWHF
+Ffti5w5/3PEzURge/2HAsh/i1o5v+oEHjjqO0gUlhnvBJ7y7e2d3vhUwqDgpdDA1JIrOKvyFqrs
UXjaZ1kqDbXFZbyd+jNL0j5oHJ1DYmKJCIYwEdsF6DRad0/N8t38bWpN4eKoPJ4uYgiLMmsYY6Kn
ML3kakZEjiUkDRzt04WzXppXWv6P5xvuIKeaiMjSYEe1GyAyaXVbOL50Co9N/xFxw0bKMN9b/Wu+
vOKnJMySfWoP7TMAtautMyqO5rHpdyO1i2GEuWnpj7hz7e93GzwiMJCzXjPjYqdyTtWtjIzM8mnA
AlylWdT2CO+k7mdF5hlyqgVLhLFEFBHwhXSfZLyDKJGQaO2HBRyVxZAWw8LHMCV5MUclr6TULKcY
AKmh+D7PNd7B6y2/whQWlozuljTqAFHZFP457QdEpY1lJfnW8p/y9VX3BvfS/c8BkBSSoipSbZfw
2rG/ZFCoCsOI8scNj/CRRV8naVbsFnikMCmqDALJmZXf5KSKG5GdsjLvph/mpaa7WZt7FYCwTCKF
ubMR22+hCQOtFUWVwdEFqkJjOK7kBmaW3UDMSOAosCUsTD/GI3Wfp8lZTcyoxNPObpgCFi1uPdcM
uoDfTvk2BaeVkBllzrwbeaz+FZJmcjel+QEaSGyvWSqqIn+efCvTSychhcFTW1/i8oXfICLju2X4
GcIi6zVSbo3m6sF/4diyyykqTUgKNubf5aHaT/F0w620ebVEjBIsEQky8qp3Qb4+yXepDh5SyIiR
95p5r+1xlmWeJmFUMzA8noKCQeFxTE5cSH1xDRvzbxMyYr3ewwuKBd5oXUjRzXNmzUl4qsCpFTN4
qPYFWtw0prT6nVPU7wAyhUHabeWWUddy/cjL8Lwcm/NbueCdm2nz8pjS7OVFCiQGbV4DkxMX89Gh
DzIgdASOAkMonmu8k7/UfpTNhXeJmRUYWLuhorZPWfTuW6LXhA4pTMJGgpS7iXmpv9BYXMuo6HG+
ey9KmFZyCYYIs6TtMQxpIzsKdnYNVFuGeb5pHtPiozg8MZa4GWNyfAR/3PIU5j6IE/crgAwhSbtt
nFw+g99N/gaumwVpcdmCW3g7tZS4kegVYar9ceVVitMrv87FA3+CJRKYEuqLK/jtpkuY2/IrbBnG
lvHAntC9+MV2hqKHh4OrC3jawdF5HFXA1dt/PFw87WyTZqL3gNIoDGFjywhr83NZkHqICmsEQyKH
U1CK8fETqAlNZlnmaRydxRR2r8Dfzg9/puktLq4+iaQZZlRyLEK5PN34ChEj2q+ufb8BSCBwpcY2
bR6d8h0qrRIMM8q3VvycX216hJJeGnrtDzrrNXN+zQ84r/rLFDyPsGEwP/UAv9/0YbYWlxI3Kzup
qp4liMINclt5HJXrAI7CQ9EeQtj5o1EoPDzt4uoiri76gBL+I5IdSdaeJJImJBPkVQvvpB4gr/KM
j51CUStGRI5geGQ2C1IP4up8r0Ck0djSoslpYWF6NVcMPge8PMeVTeHJpvmszW8mLO1+U2X9BiAp
DfJOM/cO/i9OH346CHh+66tc9953iJslvZY8PniauKDmbs6o/Cxtbp6wEeKRupv4x9abAE3ISPTo
xbTT3z3tUNQ5HJXD026fGNQ+qT5IvuIAGiGM7Yz6rqWRhSksVmSeYU3uVSYlP4DWFlX2MEZGT2RB
6gEfRL14+ApN1IiyLLMSpRSnDTgeIQWny5H8qfYJ8lL2G/Grf35XGuA0kvjvrxH9zBf8gvNshs+v
uhdTmr03v4UPng/U3M0ZlZ+hzS0QNcI8VHsjLzTeSVSW9hiQa5cGjs6T89IUVGa3PJ3dXUp7FFWO
nJeioLJoVLcSqd0+i5tVrMw8xy/Wn0dRpygqxejoMXx86GOYIoyj8kGgtOflaJeYWcodGx9iWd0C
ZEuRBVedhf2ZryDdFv+ZHBRuvJQIN0t+2gy8N/8NLnzi2RbK/veHfO+V24iZ5XhC7JC/6grZBlnV
xJzqH3FmAJ6IEeKh2ht5qemHxM3KbSmB7lRooKbUfiKmCwSWDGOK0A4Zt509y4zXwPDwcVw/7DFs
mcQWklXZ1/nVhnPxcDEwepZE0kAqTd5rYvakixnxnV/wuzNKwdDIY04kMv8ttBXvU3puv6gwQ0ja
vCznl87k1BFn8NYgg3kTo7xy2hFYhBBvv4UopvwKh27yP1KYZFUTU5NXcVHNd8gqh4hh82Dtjfy7
AzzdSx2NpqiyODq/30tjPO3i4SIDHlJ30igkE9Q7y1mVeZmjkhcBNgNCQwnJahalH8KW0W6uRYBh
IpxWtG3Dp7/A6p/cxoIZlYiM5jPPt3HBa408teE5QjKC7mN2ZZ8DSClF2Ijw6MibuOJVl9OWpHh+
gEfb4QPwzjoF74TTkEuXIdcv9QdvSrlTXqug0gwNz+CjQ/6Oqz0sYfFIXe/A42fhMyhcDpSlUbi6
iBACQ1g9uOQJGpzlrM68zJHJD6CwGRubRsbNsSLzDCEjsb3dJgRoD+G24B1zAoU//BH3hisxS2KE
X3+Px+/awH8/WMfsyBiebH6b9dlN2H1sUMu+jvnkVBsfGXgGIysm4JXaJF58hdSJUzFv/BrUplAn
TCP/3DMUfvYbSEa2a0EhEHgUCckElw26DyFMwtLi5eb/46WmH5Iwq3oET1HlyKu2fo827+lqP9+2
EOuONpRDzKji/dyr3F/7CSxhkvEc5lTfxpjoSeS8pm1STAj/3iUjFH72G/LPPYM6YRqiNoX5ha+T
O3kmSx79FZTH0aEIXx5xKR5ukMs7AI1oERhypVYpXxh+CdorgOvwyS2/pbmtntAPv0f4uJmYv3sQ
YibqyGlQLIKWnV4oiaOyfHDA/zEoNAZDwKrsPB7b+kViRjleD55WIVBZB/rytBOA3OsSRJ4ukjCr
eDf1EM81/ZCoYYGwuHTQb4gb1b4ka/87LaFY9O9lzMT83YP+Pf7Bt7EL8LXGh1jXugaUw5zqE5lZ
OoWslw2KNQ8wFWYIg4zXxpkVx/JfIz+MEAYvNbzOd9b8jrhVgmdFEA1bMR/9K+L9esx770VuWQ9m
GLRGCpOM18T05NWcW/1VCsoj76X49cY55FQzhrCDEs6uwJPB08X+KcfvhwSIRuFpB1NaiC7eYT+2
E2FF5mmGR06i0hpO0iojImtYkP4rtoj7UlYaiEIaOfct5JvvYt92M7S0oe0SQtIkXWwmbEQ5rXo2
UhoU3QyP1b9EWPZdcLHPoKhQmMLkcyMu7gjE/X7zv9BaIzRBJ88I2irD+sM9yKXvoc0EKN/VdVWe
UnMoc6q/T8FThKXB4/W3UFtYgi3jXfKLBaJfXHMhJQjBxNmzOfcT/xU4OUafgyjvtQUvheiCPOuz
Df5W92nyOkfe8zi27Eomxi8kq5r9dIfy0GYCufQ9rD/cg7bKwIqA5+IqD0tEeHjrv0kVGtBekUsH
ns6IyAjyqtDLVMw+ApBEkvfyTE6MY3bZUaA1q9KreaDuBSIyui0rrBQohbbLwQoFzZlACIO8amNW
2acosyoxheTd9FO80fJz4kYFqkuACIo61z9xHenTPaquvBa+8g1KhED1Q8cMjaKgsl3KOI1HSCbZ
lF/AU/W3EpIGSmtOqfhKR57P/6ICK+Tf0+D+tkuxiBFmZWY1D9U+jzBsysLVfLDmeIoqh9FHaqxv
ACQEni5y7eCzMM0IQpr8pfY5cl5b14FDz+u4UIGkoNoYHjmaE8s/S0EpijrPY1tv8ikY3fCEPV3E
Ufl+qCUUaNdlaHkZzaedy+tDqxl/0km+mjWMfrGJiirbpUTwjeoyXmm+m/dz7wKCsdEZzCr7L7Je
M1KY217MLuI7Go0UNvdteQbPK6C1w7WDziJixHD7iHTWJwBytEfCLOHsyqNBe2SLrfxly3OYIrRL
XSuEwNV5Tiz/ImFpY0vJc413UltYHKgutRN8/Ihvtn+CfwFIhp94ErUja6j3oOSqj2H2IxnED3h2
p1YkWise2/pFlFY4WnN8+eeJmVWB3Sd6AKciIiO81rKQd1uXIhBMSIzhyMRYcl6+T4xp2ReBw5yX
4+iS8YyODQdh8EzDGyzLrCFqRHqsFPClT4YR4eOYnPgArtY0Fut4rfmnQX7L61LwF3Sm3wKESilC
QPTKj1GngTZN03nnM6y6Gu15fe4Gd7yEQX5uRxBpPMJGgpWZZ1nU9jiGEFTbQzi65FryKt1tcLLz
8ymqPL/d/CQIA2lEOL/qODSFjuZa+xVA/gU7fKBqFsgQaM3f61/t1QP23fY8U0uuJCwtDCF4peUn
pNy6IPyvd9rL0YV+S03IoEJi5OjR1J12KqpNg+fxfmWcIeect52E6nt7SAeR864LEQ1h81LTHRRV
AaU100quxRYR9C7uhdIKU4R5uvEtcoVm0IrzqmYSlrE+YSzKvQWPo12SZilnVx0DWtGcr+PZxnlY
Mtwjubvd86qyRzE5cTGu1qTdVt5p/RNhGe/ixvj9flzVf7EeHUTFh33kGpYnQ+B6SClocCB07SeI
Acrz+jVG5HWO83TycMMywbrca6zOvo4QMCg0jvHxc8mrVI9SSKEJyxCrMht4pWURAOPjo5maPIy8
2ns1JvfW4Mx7eaYmxzEy6nfbWpxZy6Z8PaFdcFnaPa+JiQupsKowhOC99D9pdtZjyvBOfyuCSG5/
qS4hBNrzqI5GyF1yFfkcSEP6HllGsXbGVMYdfXS/GdOdo9VdRtKFL6Xmt/7OT/gIyYySj/aSdCbQ
OD6AhMQ0o5xVeTRKF/dajcm9+2P/YDNLjkBKG4Tgsfq5aJxgDFDPLqwpLQ6PzUGhcZTindSfOqob
dva63H4JFm6L/fjdVEefdgZrDhsGOQ8tJAq/w/e6iEHVldcEgUXRr3kzp4s4jdKKkIyxPPM09cVN
aA3DI8dQYY0KpLLsUQpJEeLphrcoum2gNTNLJyKFhdrL5KrcW70NBrPLJoMA18vxSvMiBNYuvC+J
q3JUW4cxPDIDgWBT4T3W5F4mLBNdBg1dXejXFIPSGgsoueZ6NgmN6FSgJw1JMaNJX3gJg0pL0J7b
b8a0T5gvdiFZNIYI0epuYVH6YQzhN2AYEz2Fguo5PaG1JiRtlmTeZ2NuC6CZEh9NlV1BQTvszaXI
vQnzF5RDlV3J1MQY0JpNuVqWZtYRkqEeaQMy8AzGxc4kZkQBWNr2T79Upwt93h7676/lG88eYw87
jE2nngop/JkD7eASEvIey4dUMPaiS/rVmG6XNl15ZKAwhcXSzOMUtYcAjohfgBRGj/dbo4Pihjbe
bF0GQlAZruCoxFgcVWBv+Ipyb2yGonYYERlATagChGRp2zpanFYs2TP5SWuNFAaHx89Ga/C0Zm3u
tcAYVF0Qw5z+5fUExvOgc89nbWA876impBA0OyCv/CgJ0+yXyPSuJK7WGlOEqc0vIuU0ojSMiM6i
1BqCpwu7rCgBxVutywOHwWZifBTg7VVaQ7IX6Qu0w+T4aDAigGZeagV6FwcSgNJFEmYNA0KTEAIa
ihvYmH8LW8S6fJPcfrR9EALleZTbNu5l15IuBBKpi6ZQuk2xeeYxjJpwBCjVr8a0p13UDqrclyQ2
abeO1dkXMQTEjAQDQ5NwdM6vuO1BCglh8m56FdrzwTY9Oa6jMmU/xYEEIyI1HfXi6/N1vXheBkWd
Y2BoEiVmJQAb8m/S5jZgiJ0L4TRql7GOvVZfWjN61mzWTRkPGdXhzm+vPPyUwdqQpvpDl/oE1X60
g0AH8S6xE+A1mjW5l1AaTCEZEZkdFCmIngGEweZCA46XBzRDwpWEZGivDGm5dwY0HJkYDUiUm2VB
eiVCWKgeCV1+WU1N6AjMoKZpc2Gh/zc7PRAR1GH1n/pSwU2ouOZ61poadPfmv5SSXE5QuPQqqsNh
tNvfxrSzc55eKwxhUltYjBM8+Br7CAzRc4Gm0pqQtFiXr2NNbgsAY6NDiRtxXL3nakzujdcSkiHK
zDigcJVL1it0yW/pqsPbQHtyRx+dzfl3/Bug1c7qjn6WPp7HqMGD2HrOuehUz7QNLSVkPZaPGsS4
ORfsA2Pa68IX05gyTFNxNWm3FoDq0OGEZLxridVF4Dfr+faVLW3KrQRKqz22guQeFw1qj1KrhPHx
EQCszG5idW6T3/C7R49AYYsIZdZwNOCoImm3Lijn3ZkV06+tStojz5dczurKODiqR7WkAybpVg3h
qz5KRAh0PxrTPoC8LitW8ipNm9cAQMwoJ2EMQO3CVjSFgaNyvJFaCghKQ2UcHhvmJ3KF2NduvKCo
HArKCfr0iF7oUj+THpIxKuzRCKDF3Uijs7rL6LNv//QfOV55HiWWBZdfS2sRhNx111MhDXRaU3vy
yYw8bBxaaZ+A1l+WkN6xtsxnb+ZVis2FdxFAVJaRNAd3mQbp6jUQHaFtL5BG+9gL8ykYDsPC1SQt
f0RRs9PWYyHdjm9yOzneEHYPcQjdb/aPNHwuzeEnnsTqoyZAm9qpQqRL0Amfz7QiZjL0qo/5V9Of
AOrh+v2Ec/t3VC+BIGhyUv73hclhsaHdUoX7UYWBqx2GRmqIhuJ4huStzEocUcQwLX/GRPtHiB0S
qDmq7MMos4aigbrCkk60BN3rm7f3DwaE1pRdcBGbDHo0nncGn0EhC20XX8qAZKJfaR7dVpgI2JR/
BwXYUjAsciyudrd35YXwRzcHH20aYNrMbVuOKzxc02JsYhj08sXvYzdegOMgUw5GmyKRyoPnIArN
iOK2D25+uzejPZYhMBBA2q0NyFRy5wLBfrJ//MSpy9CKcpovvAS3bfc4z1oIyCnWjh3C6BNPAt1/
aqwn6krK3dTxQvt9HXfoG+u6iELDtk++Htwc0cYUZquH2eJiZwv7vtG4EoIQindHxPjQ7WMgL1id
vQ7Ss8gKf2oOngcJA/P3D2I+9gDaSvrzqXeQLFJY9Gc0pTvWoXZdRl54EYsHl0Gj57+duyO9hKZW
aY649Grsf/4TB/bDYBqra0klBCgHXV2DO+e6oPe08EvKvTwrEuP45dBKiFi89HQSc632VbPeRwDS
Aiw0G6pCbDgxmGJMKTBppxsp3nsf859/8u0Ez+vmcezbpZQiZkjsj3yMRlf7I1b3oHLDa4OGc85l
+LChrFy/ASFlv3plvbaPhACVR48aRfFXP9rp/14AXN/e77hQRfxxjZJij0yhPQKQ0FBEMHZznvMf
rIOiwYLUUp5regtbhn3VoxREJfKFF0CEeijq37fyRxoGSikOmz6DtTOnQ1rvUecKJQQ4Lssrwhx3
+dWs/O63tvV83qeDZLsVs5BKIV9f6AfbgiEySnuUmHFGhQZAiUnTphxbAan37FXeIwBJrSkiOXxT
ljvvXgdGmN+vepjnNt9NBIHb6SiaMNpon2XRVRHdvq1h14ChNZVXf4zFlkQot8vURW8DkZk8FC+9
ioof3UFjoYjYhzK12/p/pUBGkMuWEZ45a5vKQ5ImzakVJ/PwtDtBWPxgTS1fQJJUe/Yk5F75B5aF
V2bjlpg0loXBtNHhanSosuODFe3iluqOf4dkSY/lO/3BOhxUXkb6/IsoZvYukuxHphXvTxrLmBNO
9I3pPo5M9xTZj8iynk0B4Xfu6PiYJmBRkNrvvG5IDMPc94QyHbRgaSi04BRymK7HkZHhmJ6B5xS3
Tfpz3e1Euh+Gj1BfXE6LuwGAwaEpRGVpEBcSO2SPZb+U7Iy56BKWDymHvOuror0JBaDYIDTl130S
Y68iKt1xp4xuNx8WPhYJFBWsy72OKawePVf/hfQ4MjEmmBjtsqnQsO8DiVprbGGzIruB5mIzCMGQ
UGWX2fTuWrCg23NdbiCKRXdNgvu8ZMc+/yKalKYvQjfCMNBp2HL66YwZPQo8r2s6SB/bOX6aZ5sL
7tN9da9gPzxc4w/oUw7vpFbArppX9UsyNWjuGAom3xSUu4ss/DaR7OoCKW8LGkiYNZSaI7okRIke
mjLtacnOuCMmsOGUk3zWYS/Et9jlfRDgeKwpjzHknDnbVXf0VZN2vUN8R2mPsIxTE5qABvIqTdZr
QnbTe2jHlVfFDkM7KsN7ZbXJPXUfzaCF75rcFp9PEx3EqMggCqrYA6HeZyLmVRsNxZUIICRiJMya
LuvfRU8ifLdDDz48B1x5Le9HLYTn9cza1n4sS3seUvWcrZZSkCqCvvRqSkzTj0z3ic1mdNO9w8OW
MZLmQAAyXhMt7nqMXVTCeFphyQhHlxwOWpEupng/tyVQfftYAhlCkvWy1BaaQEiiMkRUhnrVNkQI
qCsuRQOWhEGhI31OShc2j8ToG+NZKarjcfIXX04uB8KQ3Usc10WZgmi5QUW5gYpItOshurvJ0oCM
Yv2Moxh99Iw+o3lIjC6ksl9PV26NJGHWANBQXElRZbtMB+1MKpMkzRgIQd7LsbnQEHCJ9lNl6vLs
Bt90NCNMToxGa2cXJG2NxKCusDgYKwkDwpOC27RzLswQ5l7bQe0Pc9w557JizCDI+iU7OwHH89Ba
E6swOS7Xyqzbvs1RN3ySk99fSU2Fgbb82I/cAUjtbMU1lqb62k8gtJ9Wpg8GEesuXgZPu1Tb47GF
iQDqiku6TAftyOkuqCLDwwMYEa4BNOvydeRUPhi1rvc9nQM0KzObgtC+ZGi4epf6VGuFJSJsKSwk
7bUAMCx8DBGjpMv2dRKDve1yrJQiojXha65na9BRr/NwOKGUT8soMzgiLDj+jjtpmD6ZZ75xC8/+
4l5WzJjC5E98kuMa64hVmihDBNMGdwhQtkHjuXMYMaAGPHcv82MC2WWYzqe0jowe708lQrE292pQ
1qN3OV+jJlRGxIgCgvX5OrJedq9avci9aSiFsHgv8z4iSJhOLzmsozFST2LUEDat7mbqCkvQGqpD
oxgSnhaI4Z2PZEhrr43nURPGs+X42eg2DYbcBhzXQ8clE6KCcx56mNDJM3n6SzexYv16ME2kabIp
k+WZn99L/azpnHjHnczMthAqM9BKdwBJCQEFxeqBZQy/8OJtjar2wn3fUSUJwFNF4mYlY6On4WnI
ejm2FBb4Q2V6cOHbiyCOTIxBmL7h/E5qVcAPEvuHE20JkzXZLTQ5LaAV42PDSJhxXN0zPUAIiauK
rMw8ixBgCYNhkWOC2i/ZZSXCXvWtBoZ85DpWxW2E6yE0HcAZWmFw+ptvEjl5Js9ecjFvv/462jB9
eobrogLeszBNVm7cyBNfuonmoydz8u9+z8SYQJb6QBKewhDQ5ID5kY+TkHKvSn+sgOuzU0Emears
wyi1BiIFbMzNp8lZhylCu1BDftRqamJMIAFcFre9v8sXvv8ApCEkbLYUt/JuejUIwYjoEMZFh1JQ
PVMktVZY0mZZ2+MdLuX42JzgJqgu1ZgprD0u2SkLhSicOYdCXqOVQtmCygqDM+bPY/RllzL/hJnM
n/s6BWkEPGl3O69Ea72NQG+aLFu/gReuu4bwicdy9kMPMzom0AmJp0G0urw/bRKHzT5+j+vohZBd
kuT9biZFDoudTTho3PVe26O4qrCLoKvA1YqoEWNm6RGgIVVsZn5qBaYM9Sr80j+18UKgtcMrLYsB
sI0ox5RM2GXRvkZhyShbiovZmF+IRjMsMo2h4ekdg+R29vpCe5Q4BRh/8qmsmjgGnYPyKpsT6jdz
1Be/xLxZR/PiX++nSamO6tSepIbW2ufYCEFBSua9/gbPffhiqi88lzPffoth5QY6bLJGaqovuMif
irgH0UqTrptv+h3LypmcuBhPQ8bLsjLzL2zZcx8mCRRUkdGRwYyIDgZgUdv7bC5sJSQs9qY8vg9q
403mtixGK98APr96lh/Z1HqXg3KLKseytseRCCLSYkrysi7fJl+NWYFHtnuVI6bWiGuvp94ymJFv
4eibv8z6qZN45q47aFI+yERgaO9OJJ4AdHnDYO4TT/Dmcccy6rJLOXnVYpKmwaYPXU5NPOZLrt2w
hQSim+4kBgWVYXT0RAaFxiEEbMi9zVZnOaaM9JhEkULi6QJnVh5NxEqCELzeugRPF/a6V6Lc24YE
YRlmXmo5m3ObAZgSH02lXU5Buz0PPtIKW0ZY3PYIabcNV2smJz9EwhyAp4pddOoCS0Z3u2RnwoQJ
jD71FGb94lfkTjqWp77/PdY2NQWuvUbtIqC4K+8Oz0MYBs1a8+L997P8hOOYfvOXGRkWHHPVtbtt
TFsy0qXXKRAo7TK95Fqk0GgN76Tv86dI7+Ix6qDr6+yySaBBeQWebngTwd5PNNxrCWRLi/piPc80
zkMLSU10ICeVTcFRuZ47RqCwZYxN+YUsansUUwjKrWomJi4kr9JdTKjRGBjdGJfdr3BZGYvPOIkX
b/g4i1esQJhmR1a+r5b2vA57Z3M6zXPf/x7vTBxPYdMGpJS93ksKo8sZYQJJUWcYFJ7MuNhJKA1b
i+t4N/UgYZnskfYqEORVkSHhgZxUeiSgeT+zjtdb3iNshDticfutxZ0OmCZ/3/oyQjkgTC6ontWr
Cg2/WYDFO6k/4mqN0nBC2Y1EjCReF+wUjcaS4V4VL7arpDdffZX5b7+NMgyfMei6fT5wpHOZkBAC
YZis27qVpx99FKVUr/ezRKTLeyaEpKhyzC77PDEjgSEE76bvJ+u1BPkv3WPGwFE5Tik/ipJwFQjJ
kw1vkPZascTetw6Ve98EwCMkI7zSsthXY9rl3KrjGBEZSs4r7MKY9gjJBCsyz7K07XmkgMHhMUxN
XkXea93WxnaHI4d2U5W1q7N9QTfVWnf0D5K7wXT0x0JZXUsflWFI+CimJS/D1Ypmp4nXmu/xJ/js
skeixhAW1w062weLKvD3+leBvhnI2ydp45A0aSw28mzjfBAGZeEqLqw+AUf3pgefT9l4qfn7KA1F
pTir6puUWcNwVK4LaePfEFtGem2nKLXvh69orVHK62Ve0fQbZnZDqnN1gfOq7yRkhLCF5PWWX9Lk
rMOSkR5BIIUkr3JMSRzGzPIj0VrxfmYDb7YuJWJE+qTqV/YNtdKvlvzt5qdQXhGtPK4ZdAaGsLs+
pAx6DwZSKGIkWd72DHNbfo8tJSVmOWdU3ho0nJLdsAHCexdgPECWFAa2jHUJBClMMqqJqckrmRA7
BaU1G/IreLHp+0Hqx+vEPNy+Bq+9BaGr81w58DRsM46QJn/c8gxptxWrr2gyfdVRKywjzG1ZxMLU
MkAzsWQ851bNJOdltrmK7YVuTs7/tKdQtW/bvNT0fXIqR0Epjiu7mkmJiwKei9mlAgzJWJ9k6/ff
EoRErEubTuC3QC43h3F+zV04WmELwYtNd5L1moKSHr2t/qvY5Ed3A46TP0ekyODwYC4beDraK5Bz
0txf+4IfPNQH2LAVQ0gKKs8P1z3oD50VFh8ddA6q3Zg2DNAKUWhAjxmPPnwieFmQssMjqyss4en6
bxExJK5SfKDmh8SN6oB517UkChnxPuMM7esVlrFuKRh+B7g2zqu+izKzEktKFqafYV7r74kZ5X7i
WUrwsqixYyl+8ZugHUSxEQwD07AoqCwXVM2mJjoEYVj8rfZ53mtbQURG9ir63D/TerQiJKM81fAm
dbnNaO1wetWxTEgeRlplMYotYJs4N3ya/Iv/ovDzXyJCpv/WCD/GETXKeLn5ByxpewVDSirtoXxo
4K8pqEy3tpRAEpbxbicBHphyZ9uZu26madPmNnJC2ReZUXIRBeXR5rbwaN1n/X6InVI1Qjg4N38F
547/If/Cv3EvuhJRbMEptmBYUa4fej5aFUAp7tvyLKKPhzbIvixyC0mLrcU6frb+bwhpEwrF+eHg
q4goD+/s8yn862mK9/4YPbgC0VyPjpXAdl6EQCC5f8vVpN1GHKU4KnEOp1R8NehgZnebJAzL+EFh
E0lhEDYS3fLHDWGT8eoZFT2eOdW3k1MOtjR4sPYT1DlLA3tJdZTvaCOK+djfkO+uRJ0wlcJDf8D5
69/ITp/KV6NncmR8Akoa/LvxDZ5pfIOYGevTljl9OrW5vZ9zwoyxfObvKVNlvDfa4gPnO6y5cIb/
qN96D+t7/4vxyKPBwFhru+G7En/g7oTY+dww7G8UlINA87tNl7Eo/Qhxs6qb8U/bRiEUVW6/VLyy
S4JYqEfvUQqTgkqTNAbziWFPU2GNImxI/tXwY/5e99lu5sUKhJdCR0pwP/oxnK98FTGoBFocbvjH
Br78eIphjYKzFn6Of9W/RtyM9ymA+nzormlYtDjN1JLn9Vuu4cpPD6XpyCHotZsIfev72J/7PMaC
uWDGg9IS3WWEenPhHYraZWL8NFytmVpyMZsLi9mYn094x+GzO7jEhjBRePt9YnNnlWXLyK7B46VI
mkP45LCnqbLHYErBwvTTPFR7PSEZ7/56rCg4HvKNFzAffATlStRxM5g3vYK/nlrN5n89zANv/4qQ
lezzhhV9Pzde+IO3c5aDev0tOHw8n3u8kbbv3cZv3vgxMaMMzzDAc3cpzfIqxVWDH2Z6yQVkPQdD
wG83fphF6b+RMKt66B3tsyVdXcBRhf06hNcUNraMIHrg3fiSJ0WJMZQbhj1Fle1zdpqcdfx03Ym0
eVt9wlhP1yEE0rDIFhqYZozgjuse5jsfGc4bh8Wwpk2nddNKLDPa58HUPpdA7Rxkq5CmclU9T688
mo/ft4ZTwqP5Y+OrpNw0pu5FJzAEhrB5N/1XquxJDI9MoKgUU0s+xObCYjZ0SCLdY/cKQ9rtrcrZ
150zQjKGJcO7/F7ea6XEGtoheXzwrOXe9WfR6m0kJLoe+dlVJUkBxV+O/i4ntlZz5Zs5lvz1buYv
/DshM9kj5eOAGPu9XXLRLKPh2Qdpfvg+qCkhnqjmOyOvpeBlejUhpr2CwBA2922+lPmt/yBqWHga
rhlyP0cmLiLt1gdxbNnDbwhCMkbESAaZbqMfVZXAFCHCMkFIxnvsnCoQSGGQ8Root0bxiaH/orKT
5Ll3/Vk0OWsIyQSqF81jLGGSdlu4duDZnFA2HTcG69vW8PwLvwIj3i/g6TcJ1I5MzzB5pm0RV1Sd
QlRaHFkygc35eua2vEPEiPUiFuFXcAghWJC+nyp7EiMiEygqzbSSSzBlhBXZ59C4WDLco4gXSExh
Ykob2V5vJfa+C5ovKS0sGcaWUSxh75Lg7rviHlnVzJTEpXxs6CMkjMGYEhoDydPkrCHcUWggdhmD
y3gZjoiP5v6jvo0VkNKuWHgb83OriPVh3GefAUgDIWHRVGxkU76BDw0+G9fLckrl0Tzd8Abr87X+
TI1dPsBtIFqYfoiEOYzhkSk4WnN47HiGR2ayMvsSre5GbBnrqBbZVe7JFBamsDGEhRRm8NBFkDrR
3T54IQwMYWFKG0tEsGQYS4R6RXbzpY6vsgQGc6q/y4UD7kQQxpaCdbm3+c2mD+4Anl3/pkJhCYO/
H/VdRkWHII0Iv1n/MHeuvY+kWdIng+X2OYA6hp0ZYd5OLWGQVcqM8mnYQjCzZCJ/2vI0rnZ7WbLj
g0gKg/mpP5P3MoyPn4KHQaU1kukll5NVrazLvY7CxZbRXrvxPiBMHxQi5H+kjSVDO39EOPiOz44U
ovfTtqQwUThkvWZGRU/g6sH3MyV5IUWlCEvJW6338+uNF1JQrX7PZ3qbiDXIeCl+fPiNnD/oDLR2
WZxazmULv4HYB8HVfgVQhyciLZ5pfJMzK6YxKFxNTWQgNWaCh+ueI2JEUL1sCgCCkBFnZeZZVude
Y0x0NgmzDIgwNTmHgaGjqCssp7640geFtPeoC5ro5p89UW9+6xpFxmsiZlZxVtXXuXjA/5G0BgW9
VbP8re5mHqu/CVtGgwCj6iV/yCTlNnPlwHP53/GfxXUz5JTDhW9/iXX5WsK9rBQ+8AEkTHIqx9zm
RVw+6CwM7TK9/ChCSJ5oeJGoEe+1jtYoQkac+uJy3kk9QJk1iiHh8TgKBoYPY1ryCsJGkq3F5bQ4
m0AoLBEO3Oh9F/eRwsDTRbJeC5aMMKPkKi4d9BumJM/F0ZKQhE2FRfx+0+UsSD1AzKjYrc60ljBp
dZs5s+I47p/6PVw3i20l+Mx73+Of9S+RMEuD+Rn/ARJIo4nIMOvzm6jNN/DBQWfjum0cXzGNJel1
vJNevNsgsmUER+eYn/ozTc56hoanEDVKAIvDYrOZkryCmFFOxmumyVkbcJMMDGF3oojoPvO+fDvN
QKMoqjYKqo0yayjTS67gogH3MKvsOsKyDK3BJcOLTT/hL1uuo8l5n5hZ3n23sW46zqfdDKOjg3l4
6ncpMaJYVpI/rH+YW1bdS9Is61e7p38Dibu48JTbymeGXcLdE27CUXmksLl0wVd4qO5ZSsxynN3o
TO+rFUlONRM1Kjih7LOcVPE5IjKGq8EUkFcuq7PPMa/1D6zMvkjK9Sf2WSKKKUIdxjN6W1PzrqWA
7hQuEB0TirTWeLqIo7N4WhE1ShkSnsb0kqsYHz+bMrMKV2+j6ixIPcST9d+grrCUsJHEwNytGFU7
eEZFBvDM0T9lZGQgCIP7Nz/FFQtvJWyEQbPPovD7FEDbRG8DPzn8Zj415lqKhSYMI8Sl7+wZiNoN
VE8Vyes0A+wjmF32KaaVXEHMiOMF3dy0hiZnM2tzL7Mm9xqrMs/S7K6nqLIorTCE4feuFmCKSDfN
1YsdnpEbjIq0RIiEOYhh4WMYFzuV4ZHjGBCagCXo2NvTmmWZp3ip8Uesyr6AFCa2jAWEML1bpkDa
a2NUeHvwLGpdxvTXr/PtPox+t3v2K4DazdGiLvCHSf/Dh4fMwSm2IjtA9AxJsxxP96LcxjD8Fnpa
B/M6DIoqg6Ny1IQmMDExh5mlN1BpjfRB1JHkgKyXpaG4nLriSuqLi9laWEmruxGFpr6wPAhCdqpw
1S5l1giiRhJTRBkcnkaZOZxB4QlUWhNImGWYYtvAAQ1k3BbeTv2V+ak/sj7/FlorwjK5fV/n7a6h
Z/Ck3BSjo4N5dsZPGBEZBMDKzHrOmPcZthSasKXdv8NpDgQAdY5dFFWBP03+Jh8eModisRUpLa5Z
eCt/2vIUcTMZDF3T3ea6hJdCE/Uz+gHcBDIoAc5SUFmSZg0jo8cxIT6HsdFTKbeGYYqderrjar8f
t4emxVnXAbZtM848ksYAwkYUrcGWO/+GAtJuC2tzr/Fe2z9YlXmeemcVBhYhGQ+uewf6ipdGE97u
GroDz+T4KP4+9Q5GRgcBgpWZDZz+1qfYkK8PaBoe+/xZ7g8AtfN1FYq8KvDnyd/kw0M/gFNowrIS
/GD17/jC8h8SlnEsaW1/YwSgPIgmcD7/Wcx7/g/RXA/S3u4tbgeSp4sUVQalPRLmAEZGZzM6Mpth
keOosg/zUxyiXRX6IBI9BhI69yiEvMrQ7KxlQ/5N1ubmsirzIo3OGhQetvBzYVrrnV1zAbh5vJNO
Ry5fjti6GcSO1Bbf1kq7TVxccyb3HXkbYSHAiLAyvZrT3/o0Gwr1xI3YPjOaDxgAtbcc8fBwlMNX
R13NrWOvx/FyWGaMR2qf5frF36PRaSVpxrfdIMNEFBtwPvYFir+8Ezl/BeGzToWmVpBmF6pA+MFK
ITrA5JciRUmYA6m2D6fEHMDQyHGYwiRhDqLaHoOnt7U98VvSCNJuI3XF9zCExYbcm0GLmkWk3Fqy
XjMggnRG2B9NqbuhlEiJUFkKd/4U93Mfxbr1R9jf/Dw6VAWu02Es51WRoirwjdHXccuYj4J2Mc0Y
j2x5jk8v+R51xRQxI7LfwLPfAdS5F3TGa+Yzwy7n7olfRbsZhBlhVds6rlt0Gy83zydulvoSxcug
Rx1G/uV/o2sSGL95iPD1V6CNeC+6xG8Dk9Yeri7i6oJvGAeGtiVDPvdGby9thABXFcirNgIHDCFk
UB1idRT4aa127QEZBqLYhHPd5yj++geIjc2ETz4V8f5yhIxgaEHKTTEwVMGvJ36Ns2tOwnPSGKEy
7t/wdy5/9xsY0iK8H2ye/RIH6g2IIkaMfze/w4LWJZxeeSxRI0y5GeXKweeS8Qr8u2k+BUMQ8vIU
7v456rhJiKUbCV/+IcgXu5E+3U0gU51yYhFsI4Yto34kGCsgo6mdPlKYhIx4x3ctEQ5I8SL4zm68
izKEXPAG3rST0NPHoUsHYj9yH44ZJus0c2rFsTwx7QdMLZ0AKo+UNl9f/lNuXPYTvz5MWvsdPAeE
BNo5TpRiZGQQv5l0CydVzkS5bUgjylNNc7ntnTt4+9SjcP52P8ISmJddj/nAL/2O+K67D2ZQ9OGt
MgxEsRVvxvE4zz3tS79zz6filTe4aeIn+ezgDyJQIG025+q4ZtHtPNM4l6iRDFyIA4RteSABqB1E
OZUHrbht7PXcPPoahPZAW7R4TQz77kjS04bDQ48Ru/RipJnEc51+namK1r2Sbrv986aNLNST+u6P
4ObPMODV1bx+07sMLx8PbhrMGE/XvsR1i7/N5kIDSTPRu/DGPrVjD7Dlao+QDGHLMF9Z8VPOePO/
WZRdBwW4/WNHkD5yOIm05qO/fgfHc0gXUwGRa+eWuHu9nAw46cCwFX0m2wwhkUKScTKk0Jz+p9eo
qtXUHzuaxz48A1oytGqHzy76DmfP/wINToqkmcA9wMBzwNhA3c3BihhRlmbWcv+mp2iptLj3ptMp
llrc8pv13DVvIMcPOY6GXBOrcxvJeG0IYWBLyzeS9/ZWK4/ij+/B/dLnEFtbMFYuADOyx5KoHeQe
ioyXxVEuUxKj+d/xn+UHsUuxPZcnZ5WxZHQJAx56jGveuJnHGl4mbiQwhMRDcSCuA06FdcV3cfDI
uy2Yk4+h5iu3s+aBAdgZFwwBWrEovYZfbPg7D9e9yJZCLWARMyIYQvqmrd6D4b2eS37+O6ipY7Bv
uAnrF3futq0lEcjgDHmvgKtzJM0STiqfymeHX8KsssmEzCg4RUjGGX51mg1//hn60YcwCoqYEcNV
Lgd0keSBDqBtYt9EuWlAc1r1iXxtzHVML5kA7Z6IkNTnt/Lw1n/z5y3/4rXmxXg6D1iEjRB20LS7
3c3WvQHQSy+jZk3C/tiNWL/78S4BJILx5359nEdOFYNZ7pJxsRFcOvBUrhhwGuPio4Jm1QqkxZbc
Zn6y9n7uef+vuOSQshQtRb/xmP+/A9CORm3WacMWNh8aeDL/Pexijik5HGlEQDkgLTw3x/zUCp5o
eI2nGt5geWY9LY4f6DOEjSUtrE42k+6AlNgmrTyX/MuvomZPxr7uc1i/vRsdqkR2dBsTHb2PdNAn
ydEujioCLiEZY3R0MCeWHcmF1cdzbOkkEqFyUEUQJqBYmVnPHzY9wa82PkptoZ6wlfTDAp570DyS
gwtAnUjknlZkvQxSmMwuncwnhn2QsypnUBaq6iSVBNrLsya7meea5vNqy2Lmty5lU6GeFicdZK8U
YPrMQe237DOFgfac7QBk//ZuVKiSXDHrZ1O0AoodfkjEiFFll3FUYiyzSidySvlRTE6MxjLjgbTR
ICTazfBiyyJ+s/GfPFr3b9JeG7aMEJb2fo0o79Opzft7tQfQEkGt07+b3+XfzfMYGx3BudWzOK9q
FseWTCBmlyBkiNHxEYxOjOb6YReTc1LUFhpYnNnAutwmlmU3sDnfwMrMekxpszG/lVY3HZQB6o4u
X0XAAibHR+JpTaWd5Ij4KKqtEo5MjmVkuIah0YGUWaUgrQDEPmjwsixIr+Hxhtd5YusrfldbFBEj
StIswdPqoATPQSuBuurEJRFkA0NVYHNYfBhnVhzNB6qP56jkWEqsEv/BorflJtrTo6qI6+UQwmRT
fistThqpBJf87EyWTi3jm7fP44N/W4pMxjg8NNBvbixMMKNsTxIJLDatyLlpVmY28lTDXP5R/xrz
W1eQV2nAJm5GO6TYwX7zTf4DltI+GTYkLaLCJ5KvzGxkWdsqfrzuIYZFajgqMZbZZZOYWTqB4eFB
1ITKMGXIB5W0/P9GMyw+gmFI8BSxcAKEYHR8KJOSNpQYfgqe9tIfP8CovBwpN826XC3z0it5qWkh
81PLeD+3iZzXBthEjTBJs8xPihwExvH/VwDqHD9qVwURaSNFGIVic6GBdblN/H3r80hhU22XU2mX
cmR8FKVWkhnJcZTZJQitOSoxBkta4CkKW0sQ1VG2tmyiLrcFZYVY1rqaVjcDwCsti2nzssxLraSp
2MLGfD2Ozne0aQlJezvQHKxq6j9ehfWuvEYEzbqV7y1pN6CnetCp3LncKsMIuobkbImSgpCjMANi
c4PTgtZOJwoZCGwMYRCSVjB7yw8XHPwK6hCAuqfVim2O+LYh5OCobVPvDRUY0YJg5oXGkiYyMLHb
wwB7HKw8pMIOXlXnZyS8LiPfHd8L7o6ht++7vK87fRwC0EEGrh3ZG/rQbTl4svGH1iEAHVqHAHRo
HVq9W/8PJK6ZY9UyJxAAAAAASUVORK5CYII=
VDEOF
base64 -d > 'app/src/main/res/mipmap-xxxhdpi/ic_launcher.png' <<'VDEOF'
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
VDEOF
mkdir -p app/src/main/assets
cp mavis_void_deck.html app/src/main/assets/index.html
echo "Void Deck project ready"
