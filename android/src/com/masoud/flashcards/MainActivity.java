package com.masoud.flashcards;

import android.app.Activity;
import android.os.Bundle;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

public class MainActivity extends Activity {
    private WebView web;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        web = new WebView(this);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(true);
        s.setAllowFileAccessFromFileURLs(true);
        s.setAllowUniversalAccessFromFileURLs(true);
        web.setWebViewClient(new WebViewClient() {
            @Override
            public void onReceivedError(WebView view, WebResourceRequest request,
                                        WebResourceError error) {
                String msg = (error != null && error.getDescription() != null)
                        ? error.getDescription().toString() : "unknown error";
                view.loadData("<html><body style='font-family:sans-serif;padding:24px'>"
                        + "<h3>Load error</h3><p>" + msg + "</p></body></html>",
                        "text/html", "utf-8");
            }
        });
        setContentView(web);
        web.loadUrl("file:///android_asset/index.html");
    }
}
