from collections.abc import Sequence
from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette import status

from core.exceptions import InvalidInputError, NoResultsFound
from core.logging import logger
from core.security_headers import SECURITY_HEADERS

INTERNAL_SERVER_ERROR_DETAIL = "Internal server error"
DETAIL_KEY = "detail"


def _sanitize_errors(errors: Sequence[Any]) -> list[dict[str, Any]]:
    """Makes validation errors JSON-safe and drops the submitted input, which can echo passwords."""
    safe: list[dict[str, Any]] = []
    for err in errors:
        clean: dict[str, Any] = {
            k: v for k, v in err.items() if k not in ("input", "url")
        }
        if "ctx" in clean:
            clean["ctx"] = {
                k: (
                    str(v)
                    if not isinstance(v, (str, int, float, bool, type(None)))
                    else v
                )
                for k, v in clean["ctx"].items()
            }
        safe.append(clean)
    return safe


# HTTPException has no handler: FastAPI's built-in one already returns this envelope.
def configure_exceptions(app: FastAPI) -> None:
    """Register exception handlers so all errors are handled in one place."""

    @app.exception_handler(InvalidInputError)
    async def invalid_input_handler(
        request: Request, exc: InvalidInputError
    ) -> JSONResponse:
        logger.info("Invalid input", path=request.url.path, detail=str(exc))
        return JSONResponse(
            status_code=status.HTTP_400_BAD_REQUEST,
            content={DETAIL_KEY: str(exc)},
        )

    @app.exception_handler(NoResultsFound)
    async def no_results_handler(request: Request, exc: NoResultsFound) -> JSONResponse:
        logger.info("No results found", path=request.url.path, detail=str(exc))
        return JSONResponse(
            status_code=status.HTTP_404_NOT_FOUND,
            content={DETAIL_KEY: str(exc)},
        )

    @app.exception_handler(RequestValidationError)
    async def validation_handler(
        request: Request, exc: RequestValidationError
    ) -> JSONResponse:
        safe_errors = _sanitize_errors(exc.errors())
        logger.info(
            "Request validation error",
            path=request.url.path,
            errors=safe_errors,
        )
        return JSONResponse(
            status_code=status.HTTP_422_UNPROCESSABLE_CONTENT,
            content={DETAIL_KEY: safe_errors},
        )

    @app.exception_handler(Exception)
    async def unhandled_handler(request: Request, _exc: Exception) -> JSONResponse:
        logger.exception("Unhandled exception", path=request.url.path)
        return JSONResponse(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            content={DETAIL_KEY: INTERNAL_SERVER_ERROR_DETAIL},
            headers={k.decode(): v.decode() for k, v in SECURITY_HEADERS},
        )
