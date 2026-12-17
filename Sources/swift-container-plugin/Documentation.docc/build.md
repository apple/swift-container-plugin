# Build and package your service

Build a container image and publish it to a registry.

## Overview

The plugin exposes the command `build-container-image` which you invoke to build your service, package it in a container image and publish it to a container registry, in a single command:

```shell
% swift package --swift-sdk x86_64-swift-linux-musl \
        build-container-image --from swift:slim --repository registry.example.com/myservice
```

* The `--swift-sdk` argument specifies the Swift SDK with which to build the executable.   In this case we are using the Static Linux SDK, [installed earlier](<doc:requirements>), to build an statically-linked x86_64 Linux executable.
* The `--from` argument specifies the base image on which our service will run.   `swift:slim` is the default, but you can choose your own base image or use `scratch` if your service does not require a base image at all.
* The `--repository` argument specifies the repository to which the plugin will publish the finished image.
* Defaults for these options can also be set in a project-local `containertool.json` file; see <doc:build-container-image>.

> Note: on macOS, the plugin needs permission to connect to the network to publish the image to the registry.
>
> ```
> Plugin ‘ContainerImageBuilder’ wants permission to allow all network connections on all ports.
> Stated reason: “This command publishes images to container registries over the network”.
> Allow this plugin to allow all network connections on all ports? (yes/no)
> ```
>
> Type `yes` to continue.

```
Building for debugging...
Build of product 'containertool' complete! (4.95s)
...
Build of product 'hello-world' complete! (5.51s)
...
[ContainerImageBuilder] Found base image manifest: sha256:7bd643386c6e65cbf52f6e2c480b7a76bce8102b562d33ad2aff7c81b7169a42
[ContainerImageBuilder] Found base image configuration: sha256:b904a448fde1f8088913d7ad5121c59645b422e6f94c13d922107f027fb7a5b4
[ContainerImageBuilder] Built application layer
[ContainerImageBuilder] Uploading application layer
[ContainerImageBuilder] Layer sha256:dafa2b0c44d2cfb0be6721f079092ddf15dc8bc537fb07fe7c3264c15cb2e8e6: already exists
[ContainerImageBuilder] Layer sha256:2565d8e736345fc7ba44f9b3900c5c20eda761eee01e01841ac7b494f9db5cf6: already exists
[ContainerImageBuilder] Layer sha256:2c179bb2e4fe6a3b8445fbeb0ce5351cf24817cb0b068c75a219b12434c54a58: already exists
registry.example.com/myservice@sha256:a3f75d0932d052dd9d448a1c9040b16f9f2c2ed9190317147dee95a218faf1df
```

When the plugin finishes, it prints a reference identifying the new image.
Any standard container runtime can use the reference to pull and run your service.

### Default registry

If you don't include a registry name in the `--repository` argument, the plugin will publish your image to Docker Hub by default.

You can override the default registry by using the `--default-registry` argument or setting the `CONTAINERTOOL_DEFAULT_REGISTRY` environment variable.

The following examples show how to publish images to a local or hosted registry.

### Local registry

The plugin publishes to a registry. After publishing, your container runtime pulls the image into its local image store. A local registry lets you do both on your machine without publishing to a shared registry.

For local development with Docker, start a registry and bind its port to the loopback address:

```shell
docker run --detach --rm --name swift-local-registry \
    --publish 127.0.0.1:5000:5000 registry:3
```

From your Swift package directory, publish the statically linked x86_64 Linux build to the local registry:

```shell
swift package --swift-sdk x86_64-swift-linux-musl build-container-image \
    --from scratch --repository 127.0.0.1:5000/myservice \
    --allow-insecure-http destination --disable-netrc
```

This registry uses plain HTTP and has no authentication. Keep it on loopback and use it for local development.

Pull the image into Docker, then follow <doc:run> to run your service:

```shell
docker pull --platform linux/amd64 127.0.0.1:5000/myservice:latest
```

### Docker Hub

The following example publishes an image to a repository named `mydockerid/example` on Docker Hub.

The repository will be created if it does not already exist.

```
swift package --swift-sdk x86_64-swift-linux-musl build-container-image \
    --repository mydockerid/example
```

### GitHub Container Registry

The following example publishes an image to a repository named `mydockerid/example` on GitHub Container Registry.

The repository will be created if it does not already exist.

```
swift package --swift-sdk x86_64-swift-linux-musl build-container-image \
    --repository ghcr.io/mygithubusername/example
```

### Amazon Elastic Container Registry

The following example publishes an image to the repository named `example/test` on Amazon Elastic Container Registry.

**The repository must already exist before you push to it.**
Create a repository using the [Amazon ECR Console](https://docs.aws.amazon.com/AmazonECR/latest/userguide/repository-create.html).

```
swift package --swift-sdk x86_64-swift-linux-musl build-container-image \
    --repository 123456789012.dkr.ecr.us-west-2.amazonaws.com/example/test
```
