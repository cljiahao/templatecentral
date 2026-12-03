from typing import Literal

from pydantic import Field, field_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class CommonSettings(BaseSettings):
    """Common settings for the application."""

    model_config = SettingsConfigDict(env_file="src/.env", extra="ignore")

    PROJECT_NAME: str = Field(default="My Project")
    PROJECT_VERSION: str = Field(default="v1.0.0")
    PROJECT_DESCRIPTION: str = Field(
        default="""
        A FastAPI application built with
        [FastAPI](https://fastapi.tiangolo.com/)
        """
    )
    ENVIRONMENT: Literal["dev", "uat", "prod"] = Field(default="dev")
    EMBED_PARENT_ORIGIN: str = Field(default="")


class APISettings(BaseSettings):
    """API-specific settings."""

    model_config = SettingsConfigDict(env_file="src/.env", extra="ignore")

    FASTAPI_ROOT: str = Field(default="")
    API_PORT: int = Field(default=8000)
    CORS_ORIGINS: str = Field(default="http://localhost:3000")
    TRUST_PROXY: str = Field(default="")

    @property
    def allowed_cors(self) -> list[str]:
        if common_settings.ENVIRONMENT == "dev":
            return [
                "http://localhost:3000",
                "http://localhost:3001",
                "http://localhost:5173",
                "http://127.0.0.1:3000",
                "http://127.0.0.1:5173",
            ]
        return [
            origin.strip() for origin in self.CORS_ORIGINS.split(",") if origin.strip()
        ]

    @field_validator("FASTAPI_ROOT", mode="before")
    @classmethod
    def remove_trailing_slash(cls, value: str) -> str:
        return value.rstrip("/")


common_settings = CommonSettings()
api_settings = APISettings()
