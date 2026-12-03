# Pay relay

The one server with a fixed outgoing address, so the payment company (LinkPay) can keep it on its allow list.
It passes signed requests from the company's database on to LinkPay unchanged. It holds no payment key.
Runs on Fly.io (Singapore) as the app `caocao-pay-relay`; every push to this branch tests and deploys it.
