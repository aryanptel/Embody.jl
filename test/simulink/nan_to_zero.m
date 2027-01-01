function [ output_args ] = nan_to_zero( input_args )
% A function of an Interpreted MATLAB Function block, in the style of an older one.

output_args = input_args;
output_args(isnan(output_args))=0;
end
