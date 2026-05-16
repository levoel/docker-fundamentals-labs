"""LAB-02 — простой FastAPI ETL сервис.

Endpoints:
  GET  /healthz      -> {"status": "ok"}
  POST /process      -> {"rows": N, "sum_a": X, "sum_b": Y}
                        body: {"csv": "a,b\\n1,2\\n3,4"}

Используется как игрушечное ETL приложение для отработки сборки production-ready
Docker-образа: multi-stage, non-root, healthcheck.
"""
from io import StringIO

import pandas as pd
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel

app = FastAPI(title="lab02-etl", version="1.0.0")


class ProcessRequest(BaseModel):
    csv: str


@app.get("/healthz")
def healthz() -> dict[str, str]:
    """Health endpoint для Docker HEALTHCHECK и k8s probes."""
    return {"status": "ok"}


@app.post("/process")
def process(req: ProcessRequest) -> dict[str, int]:
    """Парсит CSV, считает количество строк и суммы по числовым колонкам a, b."""
    try:
        df = pd.read_csv(StringIO(req.csv))
    except Exception as e:
        raise HTTPException(status_code=400, detail=f"Invalid CSV: {e}") from e

    if "a" not in df.columns or "b" not in df.columns:
        raise HTTPException(status_code=400, detail="CSV должен содержать колонки 'a' и 'b'")

    return {
        "rows": int(len(df)),
        "sum_a": int(df["a"].sum()),
        "sum_b": int(df["b"].sum()),
    }
