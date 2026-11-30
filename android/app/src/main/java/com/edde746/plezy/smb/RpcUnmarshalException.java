package com.edde746.plezy.smb;

import java.io.IOException;

/** Android equivalent of the desktop-only RMI unmarshal exception used by DCE/RPC. */
public final class RpcUnmarshalException extends IOException {
    public RpcUnmarshalException(String message) {
        super(message);
    }

    public RpcUnmarshalException(String message, Exception cause) {
        super(message, cause);
    }
}
