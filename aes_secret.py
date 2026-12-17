"""AES-256-GCM for long-term secrets, with Fernet read compatibility.

New ciphertext uses AES-256-GCM (12-byte nonce, 16-byte tag). The AES-256 key
is HKDF-SHA384 derived from the existing Fernet key so operators do not rotate
keys for this change. Fernet remains AES-128-CBC and is decrypt-only.

Do not log plaintext or key bytes.

Official behavior:
- AESGCM: https://cryptography.io/en/latest/hazmat/primitives/aead/
- HKDF: https://cryptography.io/en/latest/hazmat/primitives/key-derivation-functions/
"""

from __future__ import annotations

import base64
import hmac
import hashlib
import os

from cryptography.exceptions import InvalidTag
from cryptography.fernet import Fernet, InvalidToken
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

ENC2_PREFIX = "enc2:"
_HKDF_SALT = b"mp5-aes-256-gcm-v1"
_HKDF_INFO = b"long-term-secret"


class SecretDecryptError(Exception):
    """Raised when ciphertext is missing, tampered, or uses the wrong key."""

    def __init__(self, reason: str) -> None:
        super().__init__(reason)
        self.reason = reason


def _fernet_key_bytes(fernet_key: bytes | str) -> bytes:
    if isinstance(fernet_key, str):
        fernet_key = fernet_key.encode("utf-8")
    return fernet_key.strip()


def aes256_key(fernet_key: bytes | str) -> bytes:
    raw = base64.urlsafe_b64decode(_fernet_key_bytes(fernet_key))
    if len(raw) != 32:
        raise ValueError("Fernet key must decode to 32 bytes")
    return HKDF(
        algorithm=hashes.SHA384(),
        length=32,
        salt=_HKDF_SALT,
        info=_HKDF_INFO,
    ).derive(raw)


def encrypt_aes256_gcm(plaintext: str, fernet_key: bytes | str) -> str:
    """Return enc2: + urlsafe-base64(nonce || ciphertext)."""
    nonce = os.urandom(12)
    ciphertext = AESGCM(aes256_key(fernet_key)).encrypt(
        nonce, plaintext.encode("utf-8"), None
    )
    blob = base64.urlsafe_b64encode(nonce + ciphertext).decode("ascii")
    return ENC2_PREFIX + blob


def decrypt_aes256_gcm(token: str, fernet_key: bytes | str) -> str:
    """Decrypt an enc2 token.

    A bad prefix, bad base64, or a short blob is malformed input (reason
    "decrypt"). Only a failed GCM tag is an integrity failure.
    """
    if not token.startswith(ENC2_PREFIX):
        raise SecretDecryptError("decrypt")
    try:
        raw = base64.urlsafe_b64decode(token[len(ENC2_PREFIX):].encode("ascii"))
    except Exception as exc:
        raise SecretDecryptError("decrypt") from exc
    if len(raw) < 12 + 16:
        raise SecretDecryptError("decrypt")
    nonce, ciphertext = raw[:12], raw[12:]
    try:
        plain = AESGCM(aes256_key(fernet_key)).decrypt(nonce, ciphertext, None)
    except InvalidTag as exc:
        raise SecretDecryptError("integrity") from exc
    except Exception as exc:
        raise SecretDecryptError("decrypt") from exc
    return plain.decode("utf-8")


def decrypt_stored_secret(value: str, fernet_key: bytes | str) -> str:
    """Decrypt enc2 (AES-256-GCM) or legacy enc: Fernet values.

    Legacy forms, both still accepted:
    - enc:<fernet token>
    - enc:<hmac-sha256>:<fernet token>
    """
    key = _fernet_key_bytes(fernet_key)
    if value.startswith(ENC2_PREFIX):
        return decrypt_aes256_gcm(value, key)

    if not value.startswith("enc:"):
        raise SecretDecryptError("decrypt")

    body = value[4:]
    parts = body.split(":", 1)
    if len(parts) == 2:
        expected_hmac, encrypted_token = parts
        computed_hmac = hmac.new(
            key, encrypted_token.encode("utf-8"), hashlib.sha256
        ).hexdigest()
        if not hmac.compare_digest(expected_hmac, computed_hmac):
            raise SecretDecryptError("integrity")
        token = encrypted_token
    else:
        token = parts[0]

    try:
        return Fernet(key).decrypt(token.encode("utf-8")).decode("utf-8")
    except InvalidToken as exc:
        raise SecretDecryptError("decrypt") from exc
