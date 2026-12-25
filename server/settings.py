"""Deployment identities and spending policy. Credentials are loaded separately."""

import os
import tomllib
from pathlib import Path

from pydantic import BaseModel, ConfigDict, Field, PositiveInt


class Settings(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True, hide_input_in_errors=True)
    host: str = Field(pattern=r"^[a-z0-9][a-z0-9.-]*[a-z0-9]$")
    apple_app_id: str = Field(pattern=r"^[A-Z0-9]{10}\.[a-zA-Z0-9.-]+$")
    android_package: str = Field(pattern=r"^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$")
    android_signer_sha256: str = Field(pattern=r"^[0-9a-fA-F]{64}$")
    android_min_version: PositiveInt
    database: Path
    control_dir: Path
    daily_micros: PositiveInt
    unlocked_daily_micros: int = Field(default=0, ge=0, strict=True)
    monthly_micros: PositiveInt
    client_daily_micros: PositiveInt
    client_per_minute: PositiveInt
    client_per_day: PositiveInt
    signed_per_minute: PositiveInt
    requests_in_flight: PositiveInt
    requests_waiting: PositiveInt
    queue_seconds: PositiveInt
    outstanding_per_client: PositiveInt
    activations_per_minute: PositiveInt
    activations_per_peer_minute: PositiveInt
    activation_uploads: PositiveInt
    activation_uploads_per_peer: PositiveInt
    activation_upload_seconds: PositiveInt
    voice_upload_seconds: PositiveInt

    def require_deployment(self):
        if (
            self is EXAMPLE
            or self.host.endswith(".invalid")
            or self.apple_app_id == EXAMPLE.apple_app_id
            or self.android_package == EXAMPLE.android_package
            or self.android_signer_sha256 == EXAMPLE.android_signer_sha256
            or self.database == EXAMPLE.database
            or self.control_dir == EXAMPLE.control_dir
            or not self.database.is_absolute()
            or not self.control_dir.is_absolute()
        ):
            raise ValueError("Set deployment identities and absolute paths in MBOARD_CONFIG")
        return self


def read_settings(path):
    with Path(path).open("rb") as config:
        return Settings.model_validate(tomllib.load(config))


EXAMPLE = read_settings(Path(__file__).with_name("config.example.toml"))
# Tests work from a clean checkout. The HTTP worker and management commands
# reject example settings before opening a database or reading credentials.
CONFIG = (
    read_settings(os.environ["MBOARD_CONFIG"]).require_deployment()
    if "MBOARD_CONFIG" in os.environ
    else EXAMPLE
)
