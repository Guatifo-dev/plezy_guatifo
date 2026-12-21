package com.edde746.plezy.smb;

import java.io.IOException;

/** Android equivalent of the desktop-only RMI marshal exception used by DCE/RPC. */
public final class RpcMarshalException extends IOException {
    public RpcMarshalException(String message) {
        super(message);
    }

    public RpcMarshalException(String message, Exception cause) {
        super(message, cause);
    }
}
