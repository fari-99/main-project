# Dockerfile References: https://docs.docker.com/engine/reference/builder/

FROM golang:1.27 as base

ARG APP_NAME
ENV APP_NAME=$APP_NAME

RUN mkdir -p $GOPATH/src/$APP_NAME

RUN apt-get update -y && apt-get upgrade -y && \
    apt-get install -y bash git

# this is for install wkhtmltopdf, if you want to test it
# 1. delete container you want to test (ex : ./delete-container.sh mandala)
# 2. uncommenct this line (to end of wkhtmltopdf)
# 3. rebuild your container (ex : ./container-build.sh mandala) and wait until it's done
# 4. comment again this line (to end of wkhtmltopdf)
# RUN apt-get install -y wkhtmltopdf
# end of wkhtmltopdf

WORKDIR $GOPATH/src/$APP_NAME

# DEV 
FROM base as dev 
RUN apt-get install -y \
    autoconf automake libtool gettext \
    make g++ texinfo curl

# fswatch is not available at alpine packages
# WORKDIR /root
# RUN wget https://github.com/emcrisostomo/fswatch/releases/download/1.14.0/fswatch-1.14.0.tar.gz
# RUN tar -xvzf fswatch-1.14.0.tar.gz
# WORKDIR /root/fswatch-1.14.0
# RUN ./configure
# RUN make 
# RUN make install 

# WORKDIR /home/app/src

RUN mkdir -p /go/_tools

ADD scripts/build.sh /go/_tools
ADD scripts/reflex.conf /go/_tools

RUN chmod +x /go/_tools/build.sh

# Add file watcher and swagger generator
RUN go install github.com/cespare/reflex@latest
# swag: generates swagger specs before each build (see scripts/build.sh)
RUN go install github.com/swaggo/swag/cmd/swag@v1.16.4

CMD ["reflex","-c","/go/_tools/reflex.conf"]