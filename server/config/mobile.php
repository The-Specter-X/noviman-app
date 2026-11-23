<?php

return [
    'mode' => env('NOVIMAN_MOBILE_COMMERCE', 'disabled'),
    'merchant' => env('ZARINPAL_MERCHANT_ID'),
    'public_origin' => env('NOVIMAN_CHECKOUT_ORIGIN'),
    // Map package IDs to integer rial prices in the deployment configuration.
    'prices' => json_decode(env('NOVIMAN_PACKAGE_RIALS', '{}'), true) ?: [],
];
