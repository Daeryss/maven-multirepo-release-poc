package com.example.poc.multirepo.d;

import com.example.poc.multirepo.b.ServiceB;

public class ServiceD {
    private final ServiceB b = new ServiceB();
    public String describe() { return "service-d uses " + b.describe(); }
}
