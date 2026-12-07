FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1
WORKDIR /app

# Create a non-root user to run the application
# This is a security best practice to avoid running the application as the root user, which can help mitigate potential security vulnerabilities.
# meaning -g 10001 creates a group with GID 10001, and -u 10001 creates a user with UID 10001. 
# The -M option prevents the creation of a home directory for the user, which is not needed in this case. 
# The --chown=10001:10001 option in the COPY command ensures that the files are owned by the non-root user and group, 
# further enhancing security by preventing unauthorized access to sensitive files.
RUN groupadd -g 10001 app && useradd -u 10001 -g app -M app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY --chown=10001:10001 . .
USER 10001:10001
RUN DJANGO_SECRET_KEY=build-only-not-a-runtime-secret python manage.py collectstatic --noinput
EXPOSE 8000

# The CMD instruction specifies the command to run when the container starts. 
# In this case, it runs the Gunicorn WSGI server to serve the Django application.
CMD ["gunicorn", "config.wsgi:application", "--bind", "0.0.0.0:8000", "--workers", "2", "--threads", "2", "--timeout", "30", "--graceful-timeout", "30", "--access-logfile", "-", "--error-logfile", "-"]
