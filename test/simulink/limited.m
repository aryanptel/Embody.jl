function y = limited(u)
%LIMITED Several statements, with elements and conditions.
half = u / 2; x = 2*half + 0.1;     % the same as u + 0.1
x(x > 1 & ~(u > 1.5)) = 1;
x(2) = u(1)^2 - ...
    u(2);
y = max(x, -0.5) .* x(1);
end
