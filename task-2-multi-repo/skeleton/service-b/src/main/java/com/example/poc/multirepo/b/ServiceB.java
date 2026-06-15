package com.example.poc.multirepo.b;

import com.example.poc.multirepo.a.ServiceA;

public class ServiceB {
    private final ServiceA a = new ServiceA();
    public String describe() { return "service-b uses " + a.name(); }
}
