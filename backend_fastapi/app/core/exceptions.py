from typing import Any, Dict, Optional
from fastapi import Request
from fastapi.responses import JSONResponse

class ProblemException(Exception):
    def __init__(
        self,
        status: int,
        title: str,
        code: str,
        detail: Optional[str] = None,
        extra: Optional[Dict[str, Any]] = None,
    ):
        self.status = status
        self.title = title
        self.code = code
        self.detail = detail or title
        self.extra = extra or {}
        super().__init__(self.detail)

async def problem_exception_handler(request: Request, exc: ProblemException):
    payload = {
        "type": f"https://safesignal.campus/errors/{exc.code.lower()}",
        "title": exc.title,
        "status": exc.status,
        "code": exc.code,
        "detail": exc.detail,
        **exc.extra,
    }
    return JSONResponse(
        status_code=exc.status,
        content=payload,
        media_type="application/problem+json",
    )
