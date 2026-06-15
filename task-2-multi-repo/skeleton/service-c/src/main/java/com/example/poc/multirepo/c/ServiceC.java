package com.example.poc.multirepo.c;

import com.example.poc.multirepo.a.ServiceA;

public class ServiceC {
    private final ServiceA a = new ServiceA();
    public String describe() { return "service-c uses " + a.name(); }
}
