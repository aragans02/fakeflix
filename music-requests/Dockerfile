FROM python:3.14-alpine
COPY fakeflix_requests.py /app/
USER nobody
CMD ["python3", "-u", "/app/fakeflix_requests.py", "--every", "5"]
