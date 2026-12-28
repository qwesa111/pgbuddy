package com.pgbuddy.app;

import android.view.WindowManager;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import java.util.HashSet;
import java.util.Set;

@CapacitorPlugin(name = "SecureViewer")
public class SecureViewerPlugin extends Plugin {
    private final Set<String> leases = new HashSet<>();
    private boolean previouslySecure;

    @PluginMethod
    public void acquire(PluginCall call) {
        String token = call.getString("token");
        if (token == null || token.isEmpty()) { call.reject("Protection token required"); return; }
        getActivity().runOnUiThread(() -> {
            if (leases.isEmpty()) {
                previouslySecure = (getActivity().getWindow().getAttributes().flags
                    & WindowManager.LayoutParams.FLAG_SECURE) != 0;
            }
            leases.add(token);
            getActivity().getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
            call.resolve();
        });
    }

    @PluginMethod
    public void release(PluginCall call) {
        String token = call.getString("token");
        getActivity().runOnUiThread(() -> {
            if (leases.remove(token) && leases.isEmpty() && !previouslySecure) {
                getActivity().getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
            }
            call.resolve();
        });
    }

    @Override
    protected void handleOnDestroy() {
        getActivity().runOnUiThread(() -> {
            if (!leases.isEmpty() && !previouslySecure) {
                getActivity().getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
            }
            leases.clear();
        });
    }
}
