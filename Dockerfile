FROM python:3.13-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    PORT=8000

WORKDIR /srv/app

# Зависимости отдельным слоем: он пересобирается только при смене requirements.txt
COPY app/requirements.txt ./
RUN pip install -r requirements.txt

COPY app/app.py ./

# Непривилегированный пользователь (UID 10001) и каталог данных SQLite.
# Каталог /data принадлежит ему, поэтому и именованный volume, примонтированный
# сюда впервые, наследует эти права.
RUN useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin app \
    && mkdir /data \
    && chown 10001:10001 /data
USER 10001:10001

EXPOSE 8000

CMD ["python", "app.py"]
