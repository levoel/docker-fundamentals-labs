"""LAB-03 — финальная версия DAG'а hello_de.

Идентичен templates/dags/example_dag.py.template, лежит здесь для reference.
"""
from datetime import datetime, timedelta

from airflow import DAG
from airflow.operators.bash import BashOperator
from airflow.operators.python import PythonOperator


default_args = {
    "owner": "lab03-student",
    "depends_on_past": False,
    "email_on_failure": False,
    "email_on_retry": False,
    "retries": 1,
    "retry_delay": timedelta(seconds=30),
}


def hello_python(**context):
    numbers = [1, 2, 3, 4, 5]
    total = sum(numbers)
    print(f"[hello_de] sum of {numbers} = {total}")
    print(f"[hello_de] run_id = {context['run_id']}")
    return total


with DAG(
    dag_id="hello_de",
    description="LAB-03: первый DAG для проверки compose-стенда Airflow",
    default_args=default_args,
    start_date=datetime(2026, 1, 1),
    schedule=None,
    catchup=False,
    tags=["lab03", "junior-de"],
) as dag:

    print_date = BashOperator(task_id="print_date", bash_command="date && echo 'Airflow stack alive'")
    python_hello = PythonOperator(task_id="python_hello", python_callable=hello_python)
    print_done = BashOperator(task_id="print_done", bash_command="echo '[hello_de] DAG finished'")

    print_date >> python_hello >> print_done
