FROM golang:1.26-alpine AS build
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags='-s -w' -o /jam .

FROM scratch
COPY --from=build /jam /jam
USER 65534
ENV JAM_LISTEN=0.0.0.0:8098
EXPOSE 8098
ENTRYPOINT ["/jam"]
