# Security

## Reporting a problem
Please report security problems privately, not in a public issue: go to the [Security tab](https://github.com/Arve/Kvil/security) of this repository and choose **Report a vulnerability**. You need a GitHub account.

Helpful to include:
- what can happen, and who could make it happen: a file, another device on the network, or a website
- the steps to reproduce it
- the version of macOS, and the commit you built Kvil from

Please leave out private details, such as names from your music library, file paths and network addresses. If a file is needed to show the problem, make one that contains no copyrighted music.

Kvil is made by one person, so there is no promised response time and no reward. You are welcome to describe a fix in words. Code from others is not accepted for now.

## Versions
Kvil is in early development and has no releases yet. Only the latest state of the `main` branch gets fixes.

## What matters most
- Music files, tags, images or answers from devices and websites that crash Kvil, or make it do something it should not.
- Anything that changes the user's audio files. Kvil must never do that.
- Access to the library, or to files on the Mac, for a device that the user has not allowed, or from outside the local network.
- Information that leaves the Mac without the user's consent.

Two things are known and intended:
- On a network where the user has turned on sharing, every device can see that Kvil exists, but nothing about the library.
- Kvil recognises devices by their hardware address, which another device can copy. Sharing is therefore meant only for networks the user trusts.
